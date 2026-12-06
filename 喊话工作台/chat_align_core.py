# -*- coding: utf-8 -*-
"""梦幻西游喊话对准核心引擎（与 chat-aligner.js 97px 实测字宽表保持 100% 一致）"""

from __future__ import annotations

import math
import re
from dataclasses import dataclass, field
from typing import Dict, List, Optional, Tuple


DEFAULT_WIDTHS: Dict[str, float] = {
    "cn": 14.0,
    "digit": 6.5,
    "dash": 6.0,
    "upperW": 11.0,
    "upper": 10.0,
    "lower": 9.0,
}

SAFE_MARGIN = 4.0
THIN_GAP = 48.0

FORMAT_RE = re.compile(r"#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]")
EMOJI_RE = re.compile(r"#\d+")
MASK_CODE_RE = re.compile(r"#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z]|#\d+")
DASH_CHAR_RE = re.compile(r"[-=._+#:!?/\\|,;'\"()\[\]]")
WORD_CHAR_RE = re.compile(r"^[0-9A-Za-z.]$")
CN_CHAR_RE = re.compile(r"[\u4e00-\u9fa5]")
PRICE_UNIT_RE = re.compile(r"[Ww万]$")
ITEM_START_RE = re.compile(r"^[收卖出售求免代甩低高换送清秒诚长全特]")
CLAUSE_START_RE = re.compile(r"^[收卖出售求免代甩买清换送秒找诚长低高另也还可包带满直立全单双一现]")
SPLIT_SPACE_RE = re.compile(r"[\s\u200b\ufeff]+")
EMOJI_RUN_RE = re.compile(r"(?:#\d+[ ]*){2,}")
EMOJI_GLUE_RE = re.compile(r"#(\d{2})(\d{2,})")

KEEP_WORDS = (
    "灵饰", "武器", "装备", "环装", "家具", "图纸", "地板", "现货", "丸子", "幸运",
    "神兽", "兜兜", "玉魄", "无级别", "一条龙", "买多", "可退",
    "高价", "低价", "免费", "打造", "强化", "各类", "各种", "狗托",
)


@dataclass
class AlignConfig:
    cap: float = 97.0
    emoji_w: float = 22.0
    max_emoji: int = 1
    emoji_face: str = "😮"
    style: str = "space"      # space | mix | dash | eq | alt | custom
    custom_fill: str = "-"
    auto_split: bool = True
    fill_pos: str = "smart"   # smart | mid | tail
    widths: Dict[str, float] = field(default_factory=lambda: dict(DEFAULT_WIDTHS))

    def safe_unit(self) -> float:
        vals = [v for v in self.widths.values() if v > 0]
        return min(vals) if vals else self.widths.get("dash", 6.0)


@dataclass
class Token:
    kind: str   # text | emoji | fmt
    text: str
    width: float


@dataclass
class Atom:
    text: str
    w: float
    fill: bool
    kind: str   # char | emoji | fmt


@dataclass
class AlignedItem:
    src: str
    core: str
    text: str
    width: float
    orig: float
    status: str         # safe | padded | trimmed | over | end
    under_safe: bool = False
    over: float = 0.0


@dataclass
class PreviewRow:
    tokens: List[Token]
    width: float
    raw: str
    visible: str
    matched: bool = True


def is_fullwidth(code: int) -> bool:
    return (
        code >= 0x1100
        and (
            code <= 0x115F
            or code == 0x2329
            or code == 0x232A
            or (0x2E80 <= code <= 0xA4CF and code != 0x303F)
            or (0xAC00 <= code <= 0xD7A3)
            or (0xF900 <= code <= 0xFAFF)
            or (0xFE10 <= code <= 0xFE19)
            or (0xFE30 <= code <= 0xFE6F)
            or (0xFF00 <= code <= 0xFF60)
            or (0xFFE0 <= code <= 0xFFE6)
            or (0x1F300 <= code <= 0x1FAFF)
            or (0x20000 <= code <= 0x3FFFD)
        )
    )


def px_of(ch: str, cfg: AlignConfig) -> float:
    w = cfg.widths
    if "0" <= ch <= "9":
        return w["digit"]
    if ch in ("W", "M"):
        return w["upperW"]
    if "A" <= ch <= "Z":
        return w["upper"]
    if "a" <= ch <= "z":
        return w["lower"]
    if ch == " ":
        return w["dash"]
    if DASH_CHAR_RE.match(ch):
        return w["dash"]
    if is_fullwidth(ord(ch)):
        return w["cn"]
    return 6.5


def text_width(s: str, cfg: AlignConfig) -> float:
    return sum(px_of(ch, cfg) for ch in s)


def fmt_w(v: float) -> str:
    val = round(v * 10) / 10
    if val == int(val):
        return str(int(val))
    return f"{val:.1f}"


def tokenize(line: str, cfg: AlignConfig) -> List[Token]:
    raw: List[Token] = []
    last = 0
    for m in EMOJI_RE.finditer(line):
        if m.start() > last:
            seg = line[last:m.start()]
            raw.append(Token("text", seg, text_width(seg, cfg)))
        code = m.group(0)
        dg = code[1:]
        emo, rest = code, ""
        if len(dg) >= 4:
            emo = "#" + dg[:2]
            rest = dg[2:]
        raw.append(Token("emoji", emo, cfg.emoji_w))
        if rest:
            raw.append(Token("text", rest, text_width(rest, cfg)))
        last = m.end()
    if last < len(line):
        seg = line[last:]
        raw.append(Token("text", seg, text_width(seg, cfg)))

    out: List[Token] = []
    for t in raw:
        if t.kind != "text":
            out.append(t)
            continue
        s = t.text
        x = 0
        for fm in FORMAT_RE.finditer(s):
            if fm.start() > x:
                seg = s[x:fm.start()]
                out.append(Token("text", seg, text_width(seg, cfg)))
            out.append(Token("fmt", fm.group(0), 0.0))
            x = fm.end()
        if x < len(s):
            seg = s[x:]
            out.append(Token("text", seg, text_width(seg, cfg)))
    return out


def line_width(line: str, cfg: AlignConfig) -> float:
    return sum(t.width for t in tokenize(line, cfg))


def strip_fmt(s: str) -> str:
    return FORMAT_RE.sub("", s or "")


def strip_all(s: str) -> str:
    t = FORMAT_RE.sub("", s or "")
    t = EMOJI_RE.sub("", t)
    return re.sub(r"[ =\-]", "", t).strip()


def has_info(s: str) -> bool:
    return strip_all(s) != ""


def fix_emoji_glue(s: str) -> str:
    return EMOJI_GLUE_RE.sub(r"#\1-\2", s or "")


def first_visible_width(line: Optional[str], cfg: AlignConfig) -> float:
    if not line:
        return 0.0
    for t in tokenize(line, cfg):
        if t.kind == "fmt":
            continue
        if t.kind == "emoji":
            return t.width
        if t.text:
            return px_of(t.text[0], cfg)
    return 0.0


def is_safe(w: float, cfg: AlignConfig) -> bool:
    return w > cfg.cap - cfg.safe_unit() - 0.01


def is_safe_for(w: float, next_first_w: float, cfg: AlignConfig) -> bool:
    if is_safe(w, cfg):
        return True
    if next_first_w > 0 and (w + next_first_w) > cfg.cap + SAFE_MARGIN - 0.01:
        return True
    return False


def detect_default_sym(groups: List[str]) -> str:
    eq = 0
    da = 0
    for g in groups:
        t = MASK_CODE_RE.sub("", g or "")
        eq += t.count("=")
        da += t.count("-")
    return "=" if eq > da else "-"


def fill_char_for(base: str, style: str, default_sym: str) -> Optional[str]:
    if style == "eq":
        return "="
    if style == "space":
        return " "
    if style == "dash":
        return "-"
    if style in ("custom", "alt"):
        return None
    t = MASK_CODE_RE.sub("", base or "")
    if "=" in t:
        return "="
    if "-" in t:
        return "-"
    return default_sym


def unify_symbol(line: str, sym: Optional[str]) -> str:
    if sym not in ("=", "-"):
        return line
    return re.sub(r"[-=]", sym, line)


def mask_codes(s: str) -> str:
    return MASK_CODE_RE.sub(lambda m: "\u0001" * len(m.group(0)), s)


def mid_pos(line: str) -> int:
    ms = mask_codes(line)
    last = None
    for m in re.finditer(r"\d+(?:\.\d+)?", ms):
        last = m
    if not last or last.start() == 0:
        return -1
    head = ms[:last.start()]
    if not re.search(r"[\u4e00-\u9fa5A-Za-z]", head):
        return -1
    return last.start()


def fill_units(f: str, keep_emo_sep: bool) -> List[str]:
    out: List[str] = []
    i = 0
    n = len(f)
    while i < n:
        m = re.match(r"#\d+", f[i:])
        if m:
            u = m.group(0)
            i += len(u)
            if keep_emo_sep and i < n and f[i] in "-= ":
                u += f[i]
                i += 1
            out.append(u)
        else:
            out.append(f[i])
            i += 1
    return out


def fill_string(
    gap: float,
    base: str,
    cfg: AlignConfig,
    default_sym: str,
    next_starts_digit: bool = True,
    min_gap: Optional[float] = None,
) -> str:
    if gap <= 0.2:
        return ""
    st = cfg.style
    s = ""
    left = gap
    need_left = min(gap, max(0.0, min_gap)) if min_gap is not None else gap
    had = len(EMOJI_RE.findall(base or ""))
    quota = max(0, cfg.max_emoji - had) if st in ("mix", "emoji", "custom") else 0

    sep = fill_char_for(base, st, default_sym) or default_sym
    need_sep = bool(next_starts_digit)
    emo_w = cfg.emoji_w + (cfg.widths["dash"] if need_sep else 0.0)

    if st not in ("space", "custom"):
        while quota > 0 and need_left > 0.2 and left >= emo_w - 0.01:
            s += "#32" + (sep if need_sep else "")
            left -= emo_w
            need_left -= emo_w
            quota -= 1

    if st == "custom" and cfg.custom_fill:
        is_emo = bool(EMOJI_RE.search(cfg.custom_fill))
        glued = is_emo and bool(re.search(r"\d$", cfg.custom_fill)) and need_sep
        uw = line_width(cfg.custom_fill, cfg) + (cfg.widths["dash"] if glued else 0.0)
        guard = 0
        if uw > 0:
            while need_left > 0.2 and left >= uw - 0.01 and guard < 300:
                guard += 1
                if is_emo and quota <= 0:
                    break
                s += cfg.custom_fill + (sep if glued else "")
                left -= uw
                need_left -= uw
                if is_emo:
                    quota -= 1

    sym = fill_char_for(base, st, default_sym)
    dash_w = cfg.widths["dash"]
    max_n = int(math.floor((left + 0.01) / dash_w)) if dash_w > 0 else 0
    n = min(max_n, int(math.ceil((need_left - 0.01) / dash_w))) if (need_left > 0.2 and dash_w > 0) else 0
    for i in range(n):
        if st == "eq":
            s += "="
        elif st == "space":
            s += " "
        elif st == "alt":
            s += "=" if i % 2 == 0 else "-"
        elif st == "custom":
            s += sym or default_sym
        else:
            s += sym or default_sym
    return s


def pad_with(
    line: str,
    gap: float,
    carry: str,
    base: str,
    force: bool,
    cfg: AlignConfig,
    default_sym: str,
    next_starts_digit: bool = True,
    min_gap: Optional[float] = None,
) -> str:
    pos = mid_pos(line)
    if force and pos >= 0:
        pre = line[:pos]
        m = re.search(r"[-=]+$", pre)
        if m and len(m.group(0)) >= 2:
            force = False
    f = fill_string(gap, base or (line + carry), cfg, default_sym, next_starts_digit, min_gap)
    if force:
        f = carry + f
    tail = "" if force else carry
    if not f and not tail:
        return line
    us = fill_units(f, next_starts_digit)
    emos = [u for u in us if u.startswith("#") and len(u) > 1 and u[1].isdigit()]
    syms = [u for u in us if u not in emos]
    if cfg.style == "space" or cfg.fill_pos == "tail" or pos < 0:
        return line + tail + "".join(syms) + "".join(emos)
    if cfg.fill_pos == "mid":
        k = len(syms)
    else:
        k = min(2, len(syms))
        if len(syms) - k == 1:
            k = len(syms)
        if len(syms) <= 1:
            k = 0
    return line[:pos] + "".join(syms[:k]) + line[pos:] + "".join(syms[k:]) + "".join(emos) + tail


def target_width_for(next_first_w: float, cfg: AlignConfig) -> float:
    if next_first_w > 0:
        return min(cfg.cap, max(cfg.cap - 8.0, cfg.cap - next_first_w + SAFE_MARGIN))
    return cfg.cap


def align_line(
    orig0: str,
    cfg: AlignConfig,
    force: bool = False,
    next_raw: Optional[str] = None,
    default_sym: str = "-",
) -> AlignedItem:
    orig = fix_emoji_glue(orig0)
    orig_w = line_width(orig, cfg)
    next_first_w = first_visible_width(next_raw, cfg)
    next_starts_digit = bool(next_raw and next_raw[0].isdigit())

    line = orig
    if cfg.style in ("mix", "dash", "eq"):
        line = unify_symbol(orig, fill_char_for(orig, cfg.style, default_sym))

    cap = cfg.cap
    emoji_guarded = False
    te = re.search(r"#\d+$", line)
    if te and next_starts_digit:
        if line_width(line, cfg) + cfg.widths["dash"] <= cap + 0.01:
            sc = fill_char_for(line, cfg.style, default_sym)
            line += sc if (sc and sc != " ") else default_sym
            emoji_guarded = True
        else:
            line = line[: len(line) - len(te.group(0))]
            emoji_guarded = True

    carry = ""
    tm = re.search(r"[-=]+$", line)
    if tm and has_info(line[: len(line) - len(tm.group(0))]):
        carry = tm.group(0)
        line = line[: len(line) - len(carry)]

    w = line_width(line, cfg) + line_width(carry, cfg)
    if w <= cap + 0.01:
        if is_safe_for(w, next_first_w, cfg):
            return AlignedItem(
                src=orig,
                core=line + carry,
                text=line + carry,
                width=w,
                orig=orig_w,
                status="padded" if emoji_guarded else "safe",
            )
        min_gap = max(0.0, target_width_for(next_first_w, cfg) - w)
        txt = pad_with(line, cap - w, carry, line + carry, force, cfg, default_sym, next_starts_digit, min_gap)
        nw = line_width(txt, cfg)
        changed = (txt != (line + carry)) or emoji_guarded
        return AlignedItem(
            src=orig,
            core=line + carry,
            text=txt,
            width=nw,
            orig=orig_w,
            status="padded" if changed else ("safe" if is_safe_for(nw, next_first_w, cfg) else "padded"),
            under_safe=not is_safe_for(nw, next_first_w, cfg),
        )

    # 超宽时尝试只删填充类；如果删完仍超宽，原样保留不破坏用户输入
    s = line + carry
    over = w - cap
    guard = 0
    while over > 0.01 and guard < 200:
        guard += 1
        ts = tokenize(s, cfg)
        hit = None
        for t in reversed(ts):
            if t.kind == "emoji":
                hit = t
                break
            if t.kind == "text" and re.search(r"[ =\-]", t.text):
                hit = t
                break
        if not hit:
            break
        if hit.kind == "emoji":
            s = s.replace(hit.text, "", 1)
            over -= cfg.emoji_w
        else:
            pos = s.rfind(hit.text)
            if pos < 0:
                break
            m = re.search(r"[ =\-]", hit.text)
            if not m:
                break
            k = m.start()
            s = s[: pos + k] + hit.text[k + 1 :] + s[pos + len(hit.text) :]
            over -= cfg.widths["dash"]

    nw2 = line_width(s, cfg)
    if nw2 <= cap + 0.01:
        s2 = s
        c2 = ""
        t2m = re.search(r"[-=]+$", s2)
        if t2m and has_info(s2[: len(s2) - len(t2m.group(0))]):
            c2 = t2m.group(0)
            s2 = s2[: len(s2) - len(c2)]
        min_gap2 = max(0.0, target_width_for(next_first_w, cfg) - nw2)
        t2 = (
            (s2 + c2)
            if is_safe_for(nw2, next_first_w, cfg)
            else pad_with(s2, cap - nw2, c2, s, force, cfg, default_sym, next_starts_digit, min_gap2)
        )
        t2w = line_width(t2, cfg)
        return AlignedItem(
            src=orig,
            core=s2 + c2,
            text=t2,
            width=t2w,
            orig=orig_w,
            status="trimmed",
            under_safe=not is_safe_for(t2w, next_first_w, cfg),
        )

    return AlignedItem(
        src=orig,
        core=orig,
        text=orig,
        width=orig_w,
        orig=orig_w,
        status="over",
        over=orig_w - cap,
    )


def split_atoms(group: str, cfg: AlignConfig) -> List[Atom]:
    atoms: List[Atom] = []
    for t in tokenize(group, cfg):
        if t.kind in ("emoji", "fmt"):
            atoms.append(Atom(t.text, t.width, t.kind == "emoji", t.kind))
        else:
            for ch in t.text:
                atoms.append(Atom(ch, px_of(ch, cfg), ch in " =-", "char"))
    return atoms


def _is_word(a: Optional[Atom]) -> bool:
    return bool(a and len(a.text) == 1 and WORD_CHAR_RE.match(a.text))


def _is_cn(a: Optional[Atom]) -> bool:
    return bool(a and CN_CHAR_RE.search(a.text))


def _is_price_unit(a: Optional[Atom]) -> bool:
    return bool(a and PRICE_UNIT_RE.search(a.text))


def _breaks_keep_word(atoms: List[Atom], c: int) -> bool:
    left = (atoms[c - 2].text if c >= 2 else "") + atoms[c - 1].text
    right = atoms[c].text + (atoms[c + 1].text if c + 1 < len(atoms) else "")
    pair = atoms[c - 1].text + atoms[c].text
    for kw in KEEP_WORDS:
        if len(kw) == 2 and pair == kw:
            return True
        if len(kw) == 3 and ((left + atoms[c].text) == kw or (atoms[c - 1].text + right) == kw):
            return True
    return False


def trim_filler_width(s: str, cfg: AlignConfig) -> float:
    stripped = re.sub(r"[ =\-]", "", EMOJI_RE.sub("", s or ""))
    return line_width(stripped, cfg)


def auto_split(group: str, cfg: AlignConfig) -> Tuple[List[str], int]:
    atoms = split_atoms(group, cfg)
    out: List[str] = []
    hard_cuts = 0
    i = 0
    n = len(atoms)
    while i < n:
        if i > 0:
            prev_fill = atoms[i - 1].fill
            while i < n and atoms[i].kind == "char" and atoms[i].fill:
                i += 1
            if prev_fill and i < n and atoms[i].kind == "emoji":
                look = i
                while look < n and atoms[look].kind == "emoji":
                    look += 1
                if look < n and atoms[look].kind == "char" and atoms[look].fill:
                    while look < n and atoms[look].kind == "char" and atoms[look].fill:
                        look += 1
                    i = look
            if i >= n:
                break

        j = i
        w = 0.0
        while j < n and w + atoms[j].w <= cfg.cap + 0.01:
            w += atoms[j].w
            j += 1
        while j > i and j < n and atoms[j - 1].kind == "fmt":
            j -= 1
        if j >= n:
            out.append("".join(a.text for a in atoms[i:]))
            break

        if j == i:
            j = i + 1
        elif _is_word(atoms[j - 1]) and _is_word(atoms[j]):
            if not _is_price_unit(atoms[j - 1]):
                k2 = j
                while k2 > i + 1 and _is_word(atoms[k2 - 1]) and not _is_price_unit(atoms[k2 - 1]):
                    k2 -= 1
                if k2 > i:
                    j = k2
        elif _is_cn(atoms[j - 1]) and _is_cn(atoms[j]):
            k = j
            while k > i + 1 and not atoms[k - 1].fill:
                k -= 1
            if k > i + 1:
                p = k - 1
                while p >= i and atoms[p].fill and atoms[p].kind != "emoji":
                    p -= 1
                is_item_end = p >= i and (
                    atoms[p].kind == "emoji" or bool(re.search(r"[Ww万0-9]$", atoms[p].text))
                )
                if is_item_end:
                    prefix_w = sum(atoms[q].w for q in range(i, k))
                    if prefix_w >= cfg.cap * 0.5:
                        j = k

        if j < n and _is_cn(atoms[j - 1]) and _is_cn(atoms[j]) and not ITEM_START_RE.match(atoms[j].text):
            hard_cuts += 1
        out.append("".join(a.text for a in atoms[i:j]))
        i = j

    out = [s for s in out if s.strip()]
    contentful = [s for s in out if re.sub(r"[ =\-]", "", EMOJI_RE.sub("", s)).strip()]
    if contentful:
        out = contentful
    return out, hard_cuts


def smart_split_overline(line: str, cfg: AlignConfig) -> List[str]:
    cap = cfg.cap
    if line_width(line, cfg) <= cap + 0.01:
        return [line]
    atoms = split_atoms(line, cfg)
    out: List[str] = []
    i = 0
    n = len(atoms)
    while i < n:
        if i > 0:
            while i < n and atoms[i].kind == "char" and atoms[i].fill:
                i += 1
            if i >= n:
                break
        rem_w = sum(atoms[q].w for q in range(i, n))
        if rem_w <= cap + 0.01:
            out.append("".join(a.text for a in atoms[i:]))
            break
        max_j = i
        acc = 0.0
        while max_j < n and acc + atoms[max_j].w <= cap + 0.01:
            acc += atoms[max_j].w
            max_j += 1
        if max_j == i:
            max_j = i + 1

        min_lines = math.ceil(rem_w / cap)
        ideal_w = rem_w / min_lines
        best_c = max_j
        best_score = -1e9
        cur_w = 0.0
        for c in range(i + 1, max_j + 1):
            cur_w += atoms[c - 1].w
            if c >= n:
                break
            if atoms[c - 1].kind == "fmt":
                continue
            right_w = rem_w - cur_w
            score = -200.0 if math.ceil(right_w / cap) > (min_lines - 1) else 0.0
            prev_a, next_a = atoms[c - 1], atoms[c]
            if _is_word(prev_a) and _is_word(next_a) and not _is_price_unit(prev_a):
                score -= 300.0
            if prev_a.kind == "char" and prev_a.fill and next_a.text.isdigit():
                score -= 120.0
            if prev_a.kind == "emoji":
                score += 100.0
            elif _is_price_unit(prev_a):
                score += 95.0
            elif prev_a.kind == "char" and prev_a.fill and not next_a.text.isdigit():
                score += 80.0
            if CLAUSE_START_RE.match(next_a.text):
                score += 65.0
            if _breaks_keep_word(atoms, c):
                score -= 50.0
            if cur_w < 24.0 or right_w < 24.0:
                score -= 90.0
            score -= abs(cur_w - ideal_w) * 0.6
            if score > best_score:
                best_score = score
                best_c = c
        out.append("".join(a.text for a in atoms[i:best_c]))
        i = best_c
    return [s for s in out if s.strip()]


def split_groups(line: str) -> List[str]:
    return [s for s in SPLIT_SPACE_RE.split(line) if s]


def split_input_text(raw_text: str, cfg: AlignConfig) -> Tuple[List[str], Dict[str, int]]:
    raw = (raw_text or "").replace("\r", "")
    out: List[str] = []
    stats = {"dropped": 0, "hard_cuts": 0, "smart_splits": 0}
    for line in raw.split("\n"):
        segs: List[str] = []
        for g in split_groups(line):
            gw = line_width(g, cfg)
            if cfg.auto_split and gw > cfg.cap * 1.5:
                parts, hc = auto_split(g, cfg)
                stats["hard_cuts"] += hc
                segs.extend(parts)
            elif cfg.auto_split and gw > cfg.cap + 0.01 and trim_filler_width(g, cfg) > cfg.cap + 0.01:
                parts = smart_split_overline(g, cfg)
                if len(parts) > 1:
                    stats["smart_splits"] += 1
                segs.extend(parts)
            else:
                segs.append(g)

        gl: List[str] = []
        j = 0
        while j < len(segs):
            g = segs[j]
            if not has_info(g):
                codes = "".join(FORMAT_RE.findall(g))
                body = FORMAT_RE.sub("", g)
                if codes and j + 1 < len(segs):
                    segs[j + 1] = codes + segs[j + 1]
                    if body == "":
                        segs.pop(j)
                        continue
                    segs[j] = body
                    continue
                if gl and line_width(gl[-1] + g, cfg) <= cfg.cap + 0.01:
                    gl[-1] = gl[-1] + g
                    segs.pop(j)
                    continue
                if j + 1 < len(segs) and line_width(g + segs[j + 1], cfg) <= cfg.cap + 0.01:
                    segs[j + 1] = g + segs[j + 1]
                    segs.pop(j)
                    continue
                stats["dropped"] += 1
                segs.pop(j)
                continue
            gl.append(g)
            segs.pop(j)
        out.extend(gl)
    return out, stats


def align_groups(groups: List[str], cfg: AlignConfig, force: bool = False) -> List[AlignedItem]:
    default_sym = detect_default_sym(groups)
    out: List[AlignedItem] = []
    for idx, g in enumerate(groups):
        next_raw = groups[idx + 1] if idx + 1 < len(groups) else None
        out.append(align_line(g, cfg, force=force, next_raw=next_raw, default_sym=default_sym))
    if out:
        last = out[-1]
        if last.status != "over":
            out[-1] = AlignedItem(
                src=last.src,
                core=last.core,
                text=last.core,
                width=line_width(last.core, cfg),
                orig=last.orig,
                status="end",
            )
    return out


def chunk_tokens(tokens: List[Token], cfg: AlignConfig) -> List[PreviewRow]:
    rows: List[Tuple[List[Token], float]] = []
    cur: List[Token] = []
    used = 0.0
    pending: List[Token] = []

    def flush():
        nonlocal cur, used
        if cur:
            rows.append((cur, used))
            cur = []
            used = 0.0

    def place(tok: Token):
        nonlocal pending
        if pending:
            cur.extend(pending)
            pending = []
        cur.append(tok)

    for t in tokens:
        if t.kind == "fmt":
            pending.append(t)
            continue
        if t.kind == "emoji":
            if used + t.width > cfg.cap + 0.01:
                flush()
            place(t)
            used += t.width
            continue
        chars = list(t.text)
        i = 0
        while i < len(chars):
            cw = px_of(chars[i], cfg)
            if used + cw > cfg.cap + 0.01:
                flush()
            room = cfg.cap - used
            piece = ""
            acc = 0.0
            while i < len(chars):
                c2 = px_of(chars[i], cfg)
                if acc + c2 > room + 0.01:
                    break
                piece += chars[i]
                acc += c2
                i += 1
            if piece:
                place(Token("text", piece, acc))
                used += acc
            else:
                place(Token("text", chars[i], cw))
                used += cw
                i += 1

    if pending:
        host = cur if cur else (rows[-1][0] if rows else None)
        if host is not None:
            host.extend(pending)
        else:
            rows.append((list(pending), 0.0))
        pending = []
    flush()

    out: List[PreviewRow] = []
    for toks, w in rows:
        raw = "".join(t.text for t in toks)
        vis = "".join(
            "" if t.kind == "fmt" else (cfg.emoji_face if t.kind == "emoji" else t.text)
            for t in toks
        )
        out.append(PreviewRow(tokens=toks, width=w, raw=raw, visible=vis))
    return out


def verify_preview(items: List[AlignedItem], result_text: str, cfg: AlignConfig) -> Tuple[List[PreviewRow], bool]:
    if not result_text:
        return [], True
    rows = chunk_tokens(tokenize(result_text, cfg), cfg)
    mismatches = 0
    for idx, r in enumerate(rows):
        expected = strip_fmt(items[idx].text) if idx < len(items) else None
        r.matched = expected is not None and strip_fmt(r.raw) == expected
        if not r.matched:
            mismatches += 1
    return rows, (len(rows) == len(items) and mismatches == 0)


def clean_emoji_runs(text: str) -> str:
    return EMOJI_RUN_RE.sub("#32", text or "")


FILL_SYM_ONE_RE = re.compile(r"[-=_~—－＝]")
STRIP_KEEP_FMT_RE = re.compile(r"(?:#[A-Za-z][0-9A-Fa-f]{6}|#[A-Za-z])|[-=_~—－＝]+")


def strip_all_emojis(text: str) -> Tuple[str, int]:
    cnt = len(EMOJI_RE.findall(text or ""))
    if not cnt:
        return text or "", 0
    out = EMOJI_GLUE_RE.sub(r"\2", text)
    out = EMOJI_RE.sub("", out)
    out = re.sub(r"[ \t]{2,}", " ", out)
    out = re.sub(r"^[ \t]+|[ \t]+$", "", out, flags=re.MULTILINE)
    return out, cnt


def strip_emojis_and_symbols(text: str, cfg: Optional[AlignConfig] = None) -> Tuple[str, int, int]:
    """一键删掉所有表情码和填充符号（= - _ ~ 等）；先按行拆条再清理，保留 #Y 颜色码与小数点。"""
    src = text or ""
    if not src.strip():
        return src, 0, 0
    emo_cnt = len(EMOJI_RE.findall(src))
    masked = EMOJI_RE.sub("", FORMAT_RE.sub("", src))
    sym_cnt = len(FILL_SYM_ONE_RE.findall(masked))
    if not emo_cnt and not sym_cnt:
        return src, 0, 0

    use_cfg = cfg or AlignConfig()
    groups, _ = split_input_text(src, use_cfg)
    cleaned: List[str] = []
    for g in groups:
        s = EMOJI_RE.sub("", EMOJI_GLUE_RE.sub(r"\2", g))
        s = STRIP_KEEP_FMT_RE.sub(lambda m: m.group(0) if m.group(0).startswith("#") else "", s)
        s = s.strip()
        if s:
            cleaned.append(s)
    return "\n".join(cleaned), emo_cnt, sym_cnt
