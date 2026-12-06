# -*- coding: utf-8 -*-
"""梦幻西游 · 喊话对准器 桌面端"""

from __future__ import annotations

import ctypes
import json
import sys
import tkinter as tk
from pathlib import Path
from tkinter import messagebox, simpledialog, ttk
from typing import Dict, List, Optional

ROOT = Path(__file__).resolve().parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

from chat_align_core import (  # noqa: E402
    DEFAULT_WIDTHS,
    THIN_GAP,
    AlignConfig,
    AlignedItem,
    align_groups,
    clean_emoji_runs,
    fmt_w,
    line_width,
    smart_split_overline,
    split_input_text,
    strip_emojis_and_symbols,
    verify_preview,
)

STATE_FILE = ROOT / "aligner_state.json"
ICON_FILE = ROOT / "aligner.ico"

# 浅色青绿 + 暖金主题
C_BG = "#f3f7f5"
C_CARD = "#ffffff"
C_TINT = "#f8fbf9"
C_LINE = "#dce8e2"
C_LINE_STRONG = "#bfd4ca"
C_GREEN = "#237a65"
C_GREEN_HOVER = "#1b6251"
C_GREEN_DEEP = "#15493c"
C_OK_BG = "#e8f6f0"
C_OK_FG = "#1d7a58"
C_BLUE_BG = "#eaf3fb"
C_BLUE_FG = "#1d639b"
C_WARN_BG = "#fef6e4"
C_WARN_FG = "#a56a12"
C_ERR_BG = "#fdecef"
C_ERR_FG = "#c73949"
C_GOLD = "#b7832a"
C_TEXT = "#1d2c27"
C_MUTED = "#61756e"

DEFAULT_SAMPLE = (
    "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W "
    "收神兜兜==#32 狗托幸运丸买多可退 免打武器灵饰"
)


def enable_hidpi():
    try:
        ctypes.windll.shcore.SetProcessDpiAwareness(1)
    except Exception:
        try:
            ctypes.windll.user32.SetProcessDPIAware()
        except Exception:
            pass


class ScrollableFrame(tk.Frame):
    """轻量可滚动容器，支持鼠标滚轮"""

    def __init__(self, master, bg=C_CARD, **kwargs):
        super().__init__(master, bg=bg, **kwargs)
        self.canvas = tk.Canvas(self, bg=bg, highlightthickness=0, bd=0)
        self.vbar = ttk.Scrollbar(self, orient="vertical", command=self.canvas.yview)
        self.inner = tk.Frame(self.canvas, bg=bg)
        self.inner.bind(
            "<Configure>",
            lambda _e: self.canvas.configure(scrollregion=self.canvas.bbox("all")),
        )
        self._win_id = self.canvas.create_window((0, 0), window=self.inner, anchor="nw")
        self.canvas.configure(yscrollcommand=self.vbar.set)
        self.canvas.bind(
            "<Configure>",
            lambda e: self.canvas.itemconfigure(self._win_id, width=e.width),
        )
        self.canvas.pack(side="left", fill="both", expand=True)
        self.vbar.pack(side="right", fill="y")

        self.canvas.bind("<Enter>", self._bind_wheel)
        self.canvas.bind("<Leave>", self._unbind_wheel)
        self.inner.bind("<Enter>", self._bind_wheel)
        self.inner.bind("<Leave>", self._unbind_wheel)

    def _bind_wheel(self, _e=None):
        self.canvas.bind_all("<MouseWheel>", self._on_wheel)

    def _unbind_wheel(self, _e=None):
        self.canvas.unbind_all("<MouseWheel>")

    def _on_wheel(self, event):
        if self.canvas.yview() == (0.0, 1.0):
            return
        self.canvas.yview_scroll(int(-1 * (event.delta / 120)), "units")


class ChatAlignerApp:
    def __init__(self):
        enable_hidpi()
        self.root = tk.Tk()
        self.root.title("梦幻西游 · 喊话对准器")
        self.root.geometry("1120x760")
        self.root.minsize(900, 620)
        self.root.configure(bg=C_BG)
        if ICON_FILE.exists():
            try:
                self.root.iconbitmap(str(ICON_FILE))
            except Exception:
                pass

        self.cfg = AlignConfig()
        self.presets: Dict[str, str] = {}
        self.current_groups: List[str] = []
        self.items: List[AlignedItem] = []
        self.row_widgets: List[dict] = []
        self._syncing_input = False
        self._toast_after: Optional[str] = None
        self._save_after: Optional[str] = None

        self.var_topmost = tk.BooleanVar(value=False)
        self.var_auto_split = tk.BooleanVar(value=True)
        self.var_style = tk.StringVar(value="space")
        self.var_custom = tk.StringVar(value="-")
        self.var_max_emoji = tk.IntVar(value=1)
        self.var_fill_pos = tk.StringVar(value="smart")
        self.var_preset = tk.StringVar(value="")
        self.var_adv_open = tk.BooleanVar(value=False)

        self.cal_vars: Dict[str, tk.StringVar] = {
            "cap": tk.StringVar(value="97"),
            "emoji_w": tk.StringVar(value="22"),
            "cn": tk.StringVar(value="14"),
            "digit": tk.StringVar(value="6.5"),
            "dash": tk.StringVar(value="6"),
            "upperW": tk.StringVar(value="11"),
            "upper": tk.StringVar(value="10"),
            "lower": tk.StringVar(value="9"),
        }

        self._setup_styles()
        self._build_ui()
        self._load_state()
        self.recompute(rebuild_rows=True)
        self.root.protocol("WM_DELETE_WINDOW", self._on_close)

    def _setup_styles(self):
        style = ttk.Style(self.root)
        try:
            style.theme_use("clam")
        except Exception:
            pass
        style.configure("TCombobox", fieldbackground="#ffffff", background=C_TINT)
        style.configure("Vertical.TScrollbar", background=C_LINE, troughcolor=C_TINT, arrowcolor=C_MUTED)

    def _mk_btn(self, parent, text, cmd, primary=False, gold=False, danger=False, small=False):
        if primary:
            bg, fg, hbg, bd = C_GREEN, "#ffffff", C_GREEN_HOVER, C_GREEN
        elif gold:
            bg, fg, hbg, bd = C_WARN_BG, C_GOLD, "#f7e8c4", "#e3c584"
        elif danger:
            bg, fg, hbg, bd = "#ffffff", C_ERR_FG, C_ERR_BG, C_LINE
        else:
            bg, fg, hbg, bd = "#ffffff", C_TEXT, C_TINT, C_LINE_STRONG

        font = ("Microsoft YaHei UI", 8 if small else 9, "bold" if (primary or gold) else "normal")
        padx = 6 if small else 11
        pady = 2 if small else 5
        btn = tk.Button(
            parent,
            text=text,
            command=cmd,
            bg=bg,
            fg=fg,
            activebackground=hbg,
            activeforeground=fg,
            relief="flat",
            bd=0,
            highlightthickness=1,
            highlightbackground=bd,
            highlightcolor=C_GREEN,
            font=font,
            padx=padx,
            pady=pady,
            cursor="hand2",
        )
        btn.bind("<Enter>", lambda _e: btn.configure(bg=hbg))
        btn.bind("<Leave>", lambda _e: btn.configure(bg=bg))
        return btn

    def _mk_card(self, parent, title: str, subtitle: str = ""):
        outer = tk.Frame(
            parent,
            bg=C_CARD,
            highlightthickness=1,
            highlightbackground=C_LINE,
            bd=0,
        )
        head = tk.Frame(outer, bg=C_CARD)
        head.pack(fill="x", padx=12, pady=(10, 6))
        tk.Label(
            head,
            text=title,
            bg=C_CARD,
            fg=C_GREEN_DEEP,
            font=("Microsoft YaHei UI", 10, "bold"),
        ).pack(side="left")
        if subtitle:
            tk.Label(
                head,
                text=subtitle,
                bg=C_CARD,
                fg=C_MUTED,
                font=("Microsoft YaHei UI", 8),
            ).pack(side="left", padx=(8, 0))
        body = tk.Frame(outer, bg=C_CARD)
        body.pack(fill="both", expand=True, padx=12, pady=(0, 10))
        return outer, head, body

    def _build_ui(self):
        # ---------- 顶部栏 ----------
        top = tk.Frame(self.root, bg=C_CARD, highlightthickness=1, highlightbackground=C_LINE)
        top.pack(fill="x", padx=12, pady=(10, 8))

        left_hd = tk.Frame(top, bg=C_CARD)
        left_hd.pack(side="left", padx=12, pady=8)
        tk.Label(
            left_hd,
            text="梦幻西游 · 喊话对准器",
            bg=C_CARD,
            fg=C_GREEN_DEEP,
            font=("Microsoft YaHei UI", 13, "bold"),
        ).pack(side="left")
        tk.Label(
            left_hd,
            text="97px 实测字宽 · 智能拆行不删字",
            bg=C_CARD,
            fg=C_MUTED,
            font=("Microsoft YaHei UI", 9),
        ).pack(side="left", padx=(10, 0), pady=(2, 0))

        right_hd = tk.Frame(top, bg=C_CARD)
        right_hd.pack(side="right", padx=12, pady=8)

        tk.Label(right_hd, text="常用方案:", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 9)).pack(
            side="left", padx=(0, 4)
        )
        self.preset_combo = ttk.Combobox(
            right_hd, textvariable=self.var_preset, state="readonly", width=16, font=("Microsoft YaHei UI", 9)
        )
        self.preset_combo.pack(side="left", padx=(0, 6))
        self.preset_combo.bind("<<ComboboxSelected>>", self._on_select_preset)

        self._mk_btn(right_hd, "保存方案", self._save_preset, small=True).pack(side="left", padx=(0, 4))
        self._mk_btn(right_hd, "删方案", self._delete_preset, danger=True, small=True).pack(side="left", padx=(0, 10))

        chk_top = tk.Checkbutton(
            right_hd,
            text="📌 窗口置顶",
            variable=self.var_topmost,
            command=self._toggle_topmost,
            bg=C_CARD,
            fg=C_GREEN_DEEP,
            activebackground=C_CARD,
            selectcolor=C_CARD,
            font=("Microsoft YaHei UI", 9, "bold"),
            cursor="hand2",
        )
        chk_top.pack(side="left")

        # ---------- 主体双栏 ----------
        main = tk.Frame(self.root, bg=C_BG)
        main.pack(fill="both", expand=True, padx=12, pady=(0, 10))
        main.columnconfigure(0, weight=13)
        main.columnconfigure(1, weight=10)
        main.rowconfigure(0, weight=1)

        left_col = tk.Frame(main, bg=C_BG)
        left_col.grid(row=0, column=0, sticky="nsew", padx=(0, 8))
        right_col = tk.Frame(main, bg=C_BG)
        right_col.grid(row=0, column=1, sticky="nsew")

        # ===== 左上：输入卡 =====
        c_in, _, b_in = self._mk_card(left_col, "1. 粘贴或输入喊话", "整段粘贴自动拆行；空格/回车可直接分条")
        c_in.pack(fill="x", pady=(0, 8))

        self.input_text = tk.Text(
            b_in,
            height=4,
            wrap="word",
            bg=C_TINT,
            fg=C_TEXT,
            insertbackground=C_GREEN,
            relief="flat",
            highlightthickness=1,
            highlightbackground=C_LINE_STRONG,
            highlightcolor=C_GREEN,
            font=("Consolas", 10),
            padx=8,
            pady=6,
        )
        self.input_text.pack(fill="x")
        self.input_text.bind("<KeyRelease>", self._on_input_change)
        self.input_text.bind("<<Paste>>", lambda _e: self.root.after(10, self._on_input_change))

        bar1 = tk.Frame(b_in, bg=C_CARD)
        bar1.pack(fill="x", pady=(8, 0))
        self._mk_btn(bar1, "📋 一键复制成品", self.copy_result, primary=True).pack(side="left", padx=(0, 6))
        self._mk_btn(bar1, "⚡ 展开成逐行", self.expand_to_lines, gold=True).pack(side="left", padx=(0, 6))
        self._mk_btn(bar1, "🚫 删表情和符号", self.do_strip_emojis).pack(side="left", padx=(0, 6))
        self._mk_btn(bar1, "🧹 压连排表情", self.do_clean_emojis).pack(side="left", padx=(0, 6))
        self._mk_btn(bar1, "清空", self.do_clear).pack(side="left")

        bar2 = tk.Frame(b_in, bg=C_CARD)
        bar2.pack(fill="x", pady=(6, 0))
        tk.Checkbutton(
            bar2,
            text="自动拆条 + 超宽短句智能分成两行（不删字）",
            variable=self.var_auto_split,
            command=self._on_config_change,
            bg=C_CARD,
            fg=C_TEXT,
            activebackground=C_CARD,
            selectcolor=C_CARD,
            font=("Microsoft YaHei UI", 8),
            cursor="hand2",
        ).pack(side="left")
        self.lbl_input_tip = tk.Label(bar2, text="", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 8))
        self.lbl_input_tip.pack(side="right")

        # ===== 左下：逐条改字与调序卡 =====
        c_rows, _, b_rows = self._mk_card(left_col, "2. 逐条改字与调序", "直接改某一行价格/文字，敲空格或回车自动拆行")
        c_rows.pack(fill="both", expand=True)

        self.lbl_rows_tip = tk.Label(
            b_rows, text="", bg=C_CARD, fg=C_OK_FG, font=("Microsoft YaHei UI", 8), anchor="w", justify="left"
        )
        self.lbl_rows_tip.pack(fill="x", pady=(0, 6))

        # 表头
        hdr = tk.Frame(b_rows, bg=C_TINT, highlightthickness=1, highlightbackground=C_LINE)
        hdr.pack(fill="x")
        tk.Label(hdr, text="#", width=3, bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(side="left", padx=2)
        tk.Label(hdr, text="原文（直接编辑）", width=22, anchor="w", bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(
            side="left", padx=4
        )
        tk.Label(hdr, text="宽度/状态", width=15, anchor="w", bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(
            side="left", padx=4
        )
        tk.Label(hdr, text="对齐结果", anchor="w", bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(
            side="left", fill="x", expand=True, padx=4
        )
        tk.Label(hdr, text="操作", width=16, anchor="e", bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(
            side="right", padx=6
        )

        self.rows_scroll = ScrollableFrame(b_rows, bg=C_CARD)
        self.rows_scroll.pack(fill="both", expand=True, pady=(2, 6))

        add_bar = tk.Frame(b_rows, bg=C_CARD)
        add_bar.pack(fill="x")
        self.add_entry = tk.Entry(
            add_bar,
            bg=C_TINT,
            fg=C_TEXT,
            insertbackground=C_GREEN,
            relief="flat",
            highlightthickness=1,
            highlightbackground=C_LINE_STRONG,
            highlightcolor=C_GREEN,
            font=("Consolas", 10),
        )
        self.add_entry.pack(side="left", fill="x", expand=True, ipady=4, padx=(0, 6))
        self.add_entry.bind("<Return>", lambda _e: self.add_new_row())
        self._mk_btn(add_bar, "+ 加一条", self.add_new_row, gold=True).pack(side="right")

        # ===== 右上：成品卡 =====
        c_res, _, b_res = self._mk_card(right_col, "3. 成品（直接粘进游戏）", "无换行符，游戏自动按 97px 折行")
        c_res.pack(fill="x", pady=(0, 8))

        self.result_text = tk.Text(
            b_res,
            height=3,
            wrap="char",
            bg=C_TINT,
            fg=C_GREEN_DEEP,
            relief="flat",
            highlightthickness=1,
            highlightbackground=C_LINE_STRONG,
            font=("Consolas", 10),
            padx=8,
            pady=6,
        )
        self.result_text.pack(fill="x")

        rbar = tk.Frame(b_res, bg=C_CARD)
        rbar.pack(fill="x", pady=(6, 0))
        self._mk_btn(rbar, "📋 复制成品", self.copy_result, primary=True).pack(side="left")
        self.lbl_toast = tk.Label(rbar, text="准备就绪", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 8))
        self.lbl_toast.pack(side="left", padx=(10, 0))

        # ===== 右中：游戏内 97px 折行预览卡 =====
        c_pv, _, b_pv = self._mk_card(right_col, "4. 游戏内 97px 折行预览", "按成品实时模拟游戏对话框")
        c_pv.pack(fill="both", expand=True, pady=(0, 8))

        self.lbl_pv_status = tk.Label(
            b_pv, text="", bg=C_CARD, fg=C_OK_FG, font=("Microsoft YaHei UI", 8, "bold"), anchor="w"
        )
        self.lbl_pv_status.pack(fill="x", pady=(0, 6))

        self.pv_scroll = ScrollableFrame(b_pv, bg=C_TINT)
        self.pv_scroll.configure(highlightthickness=1, highlightbackground=C_LINE)
        self.pv_scroll.pack(fill="both", expand=True)

        # ===== 右下：紧凑填充设置与校准 =====
        c_opt, _, b_opt = self._mk_card(right_col, "5. 填充风格与字宽校准")
        c_opt.pack(fill="x")

        srow = tk.Frame(b_opt, bg=C_CARD)
        srow.pack(fill="x", pady=(0, 5))
        tk.Label(srow, text="风格:", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(side="left", padx=(0, 4))
        for val, lbl in [("space", "空格"), ("mix", "混搭"), ("eq", "全="), ("dash", "全-"), ("alt", "交替"), ("custom", "自定义")]:
            tk.Radiobutton(
                srow,
                text=lbl,
                variable=self.var_style,
                value=val,
                command=self._on_config_change,
                bg=C_CARD,
                fg=C_TEXT,
                activebackground=C_CARD,
                selectcolor=C_CARD,
                font=("Microsoft YaHei UI", 8),
                cursor="hand2",
            ).pack(side="left", padx=(0, 4))

        self.custom_entry = tk.Entry(
            srow,
            textvariable=self.var_custom,
            width=6,
            bg=C_TINT,
            fg=C_TEXT,
            relief="flat",
            highlightthickness=1,
            highlightbackground=C_LINE_STRONG,
            font=("Consolas", 9),
        )
        self.custom_entry.pack(side="left", padx=(2, 0))
        self.custom_entry.bind("<KeyRelease>", lambda _e: self._on_config_change())

        erow = tk.Frame(b_opt, bg=C_CARD)
        erow.pack(fill="x", pady=(0, 5))
        tk.Label(erow, text="每条最多表情:", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(side="left")
        self._mk_btn(erow, "−", lambda: self._step_emoji(-1), small=True).pack(side="left", padx=(4, 2))
        tk.Label(erow, textvariable=self.var_max_emoji, width=2, bg=C_CARD, fg=C_GREEN_DEEP, font=("Consolas", 9, "bold")).pack(
            side="left"
        )
        self._mk_btn(erow, "+", lambda: self._step_emoji(1), small=True).pack(side="left", padx=(2, 10))

        tk.Label(erow, text="补在哪:", bg=C_CARD, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(side="left", padx=(0, 4))
        for val, lbl in [("smart", "智能"), ("mid", "名称后"), ("tail", "行尾")]:
            tk.Radiobutton(
                erow,
                text=lbl,
                variable=self.var_fill_pos,
                value=val,
                command=self._on_config_change,
                bg=C_CARD,
                fg=C_TEXT,
                activebackground=C_CARD,
                selectcolor=C_CARD,
                font=("Microsoft YaHei UI", 8),
                cursor="hand2",
            ).pack(side="left", padx=(0, 4))

        adv_hd = tk.Frame(b_opt, bg=C_CARD)
        adv_hd.pack(fill="x")
        self.btn_adv = tk.Button(
            adv_hd,
            text="▸ 高级：换分辨率 / 换字体时微调字宽",
            command=self._toggle_adv,
            bg=C_CARD,
            fg=C_GREEN,
            activebackground=C_CARD,
            relief="flat",
            bd=0,
            font=("Microsoft YaHei UI", 8),
            cursor="hand2",
        )
        self.btn_adv.pack(side="left")

        self.adv_box = tk.Frame(b_opt, bg=C_TINT, highlightthickness=1, highlightbackground=C_LINE)
        cal_labels = [
            ("cap", "行宽"), ("emoji_w", "表情"), ("cn", "汉字"), ("digit", "数字"),
            ("dash", "符号"), ("upperW", "大写W"), ("upper", "大写"), ("lower", "小写"),
        ]
        for idx, (k, name) in enumerate(cal_labels):
            r, c = divmod(idx, 4)
            cell = tk.Frame(self.adv_box, bg=C_TINT)
            cell.grid(row=r, column=c, sticky="w", padx=6, pady=3)
            tk.Label(cell, text=name, bg=C_TINT, fg=C_MUTED, font=("Microsoft YaHei UI", 8)).pack(side="left", padx=(0, 3))
            ent = tk.Entry(
                cell,
                textvariable=self.cal_vars[k],
                width=5,
                justify="center",
                bg="#ffffff",
                fg=C_TEXT,
                relief="flat",
                highlightthickness=1,
                highlightbackground=C_LINE_STRONG,
                font=("Consolas", 8),
            )
            ent.pack(side="left")
            ent.bind("<KeyRelease>", lambda _e: self._on_config_change())
        self._mk_btn(self.adv_box, "恢复默认97px", self._reset_cal, small=True).grid(
            row=2, column=0, columnspan=4, sticky="w", padx=6, pady=(2, 5)
        )

    # ---------- 配置同步 ----------
    def _sync_cfg(self):
        self.cfg.auto_split = bool(self.var_auto_split.get())
        self.cfg.style = self.var_style.get() or "space"
        self.cfg.custom_fill = self.var_custom.get() or "-"
        self.cfg.max_emoji = max(0, min(4, int(self.var_max_emoji.get())))
        self.cfg.fill_pos = self.var_fill_pos.get() or "smart"

        def parse_pos(key: str, default: float, lo: float, hi: float) -> float:
            try:
                v = float(self.cal_vars[key].get())
                if lo <= v <= hi:
                    return v
            except Exception:
                pass
            return default

        self.cfg.cap = parse_pos("cap", 97.0, 40.0, 200.0)
        self.cfg.emoji_w = parse_pos("emoji_w", 22.0, 6.0, 40.0)
        for k, d in DEFAULT_WIDTHS.items():
            self.cfg.widths[k] = parse_pos(k, d, 1.0, 40.0)

    def _toggle_topmost(self):
        self.root.attributes("-topmost", bool(self.var_topmost.get()))
        self._schedule_save()

    def _toggle_adv(self):
        opened = not self.var_adv_open.get()
        self.var_adv_open.set(opened)
        if opened:
            self.btn_adv.configure(text="▾ 高级：换分辨率 / 换字体时微调字宽")
            self.adv_box.pack(fill="x", pady=(4, 0))
        else:
            self.btn_adv.configure(text="▸ 高级：换分辨率 / 换字体时微调字宽")
            self.adv_box.pack_forget()

    def _step_emoji(self, delta: int):
        v = max(0, min(4, self.var_max_emoji.get() + delta))
        self.var_max_emoji.set(v)
        self._on_config_change()

    def _reset_cal(self):
        self.cal_vars["cap"].set("97")
        self.cal_vars["emoji_w"].set("22")
        for k, d in DEFAULT_WIDTHS.items():
            self.cal_vars[k].set(fmt_w(d))
        self._on_config_change()

    # ---------- 输入/计算/渲染 ----------
    def _get_raw_input(self) -> str:
        return self.input_text.get("1.0", "end-1c")

    def _set_raw_input(self, text: str):
        self._syncing_input = True
        try:
            self.input_text.delete("1.0", "end")
            self.input_text.insert("1.0", text)
        finally:
            self._syncing_input = False

    def _on_input_change(self, _event=None):
        if self._syncing_input:
            return
        self.recompute(rebuild_rows=True)
        self._schedule_save()

    def _on_config_change(self):
        self.recompute(rebuild_rows=True)
        self._schedule_save()

    def recompute(self, rebuild_rows: bool = True):
        self._sync_cfg()
        raw = self._get_raw_input()
        groups, stats = split_input_text(raw, self.cfg)
        self.current_groups = groups
        self.items = align_groups(groups, self.cfg, force=False)

        # 输入提示
        if not raw.strip():
            self.lbl_input_tip.configure(text="等待粘贴或输入喊话", fg=C_MUTED)
        elif stats["smart_splits"] > 0:
            self.lbl_input_tip.configure(
                text=f"✨ 已自动把 {stats['smart_splits']} 条超宽短句按语义拆成两行", fg=C_BLUE_FG
            )
        elif stats["hard_cuts"] > 0:
            self.lbl_input_tip.configure(
                text=f"⚠ 有 {stats['hard_cuts']} 处落在两汉字间，请确认没劈词", fg=C_WARN_FG
            )
        else:
            self.lbl_input_tip.configure(text=f"已识别 {len(groups)} 条", fg=C_OK_FG)

        if rebuild_rows:
            self._render_rows()
        else:
            self._refresh_row_badges()

        self._render_result_and_preview()

    def _badge_info(self, it: AlignedItem):
        added = max(0.0, it.width - it.orig)
        if it.status == "over":
            return f"多{fmt_w(it.width - self.cfg.cap)}px", C_ERR_BG, C_ERR_FG
        if it.status == "trimmed":
            return "删多余填充", C_BLUE_BG, C_BLUE_FG
        if it.status == "safe":
            return "已对齐", C_OK_BG, C_OK_FG
        if it.status == "end":
            return "末条·不补", C_OK_BG, C_OK_FG
        if self.cfg.cap - it.orig > THIN_GAP:
            return f"偏短·补{fmt_w(added)}px", C_WARN_BG, C_WARN_FG
        return f"补{fmt_w(added)}px", C_BLUE_BG, C_BLUE_FG

    def _width_sub(self, it: AlignedItem) -> str:
        cap_s = fmt_w(self.cfg.cap)
        if it.status in ("padded", "trimmed") and abs(it.width - it.orig) > 0.05:
            return f"{fmt_w(it.orig)}→{fmt_w(it.width)}/{cap_s}"
        return f"{fmt_w(it.orig)}/{cap_s}px"

    def _render_rows(self):
        for w in self.rows_scroll.inner.winfo_children():
            w.destroy()
        self.row_widgets = []

        if not self.items:
            tk.Label(
                self.rows_scroll.inner,
                text="先在上方粘贴一整段游戏喊话，或在下方直接“+ 加一条”",
                bg=C_CARD,
                fg=C_MUTED,
                font=("Microsoft YaHei UI", 9),
                pady=20,
            ).pack(fill="x")
            self.lbl_rows_tip.configure(text="")
            return

        over_cnt = sum(1 for it in self.items if it.status == "over")
        if over_cnt:
            self.lbl_rows_tip.configure(
                text=f"⚠ 有 {over_cnt} 条超过 {fmt_w(self.cfg.cap)}px：点右侧「拆」按语义拆成两行，或直接改短",
                fg=C_ERR_FG,
            )
        else:
            self.lbl_rows_tip.configure(
                text=f"✓ 共 {len(self.items)} 条全部对齐，直接复制成品即可（下方随时改字或调顺序）",
                fg=C_OK_FG,
            )

        total = len(self.items)
        for idx, it in enumerate(self.items):
            row_f = tk.Frame(self.rows_scroll.inner, bg=C_CARD, highlightthickness=1, highlightbackground="#edf3f0")
            row_f.pack(fill="x", pady=2)

            tk.Label(
                row_f, text=str(idx + 1), width=3, bg=C_CARD, fg=C_MUTED, font=("Consolas", 9)
            ).pack(side="left", padx=2)

            var_src = tk.StringVar(value=it.src)
            ent = tk.Entry(
                row_f,
                textvariable=var_src,
                width=22,
                bg=C_TINT,
                fg=C_TEXT,
                insertbackground=C_GREEN,
                relief="flat",
                highlightthickness=1,
                highlightbackground=C_LINE,
                highlightcolor=C_GREEN,
                font=("Consolas", 9),
            )
            ent.pack(side="left", padx=4, pady=3, ipady=3)
            ent.bind("<KeyRelease>", lambda _e, i=idx, v=var_src: self._on_row_inline_edit(i, v.get()))
            ent.bind("<Return>", lambda _e: self.recompute(rebuild_rows=True))
            ent.bind("<FocusOut>", lambda _e, v=var_src: self._on_row_blur(v.get()))

            b_txt, b_bg, b_fg = self._badge_info(it)
            meta_f = tk.Frame(row_f, bg=C_CARD, width=108)
            meta_f.pack(side="left", padx=4)
            lbl_badge = tk.Label(meta_f, text=b_txt, bg=b_bg, fg=b_fg, font=("Microsoft YaHei UI", 7, "bold"), padx=5, pady=1)
            lbl_badge.pack(anchor="w")
            lbl_w = tk.Label(meta_f, text=self._width_sub(it), bg=C_CARD, fg=C_MUTED, font=("Consolas", 8))
            lbl_w.pack(anchor="w")

            lbl_res = tk.Label(
                row_f,
                text=it.text,
                bg=C_CARD,
                fg=C_ERR_FG if it.status == "over" else C_GREEN_DEEP,
                font=("Consolas", 9),
                anchor="w",
            )
            lbl_res.pack(side="left", fill="x", expand=True, padx=4)

            acts = tk.Frame(row_f, bg=C_CARD)
            acts.pack(side="right", padx=4)
            if it.orig > self.cfg.cap + 0.01:
                self._mk_btn(acts, "拆", lambda i=idx: self._split_row(i), gold=True, small=True).pack(side="left", padx=1)
            if idx < total - 1 and (self.cfg.cap - it.orig) > THIN_GAP:
                self._mk_btn(acts, "移末", lambda i=idx: self._move_to_end(i), gold=True, small=True).pack(side="left", padx=1)
            if idx > 0:
                self._mk_btn(acts, "↑", lambda i=idx: self._move_row(i, -1), small=True).pack(side="left", padx=1)
            if idx < total - 1:
                self._mk_btn(acts, "↓", lambda i=idx: self._move_row(i, 1), small=True).pack(side="left", padx=1)
            if idx > 0:
                self._mk_btn(acts, "并", lambda i=idx: self._join_prev(i), small=True).pack(side="left", padx=1)
            self._mk_btn(acts, "×", lambda i=idx: self._delete_row(i), danger=True, small=True).pack(side="left", padx=1)

            self.row_widgets.append({"badge": lbl_badge, "w": lbl_w, "res": lbl_res, "var": var_src})

    def _refresh_row_badges(self):
        if len(self.items) != len(self.row_widgets):
            return
        for it, w in zip(self.items, self.row_widgets):
            b_txt, b_bg, b_fg = self._badge_info(it)
            w["badge"].configure(text=b_txt, bg=b_bg, fg=b_fg)
            w["w"].configure(text=self._width_sub(it))
            w["res"].configure(text=it.text, fg=C_ERR_FG if it.status == "over" else C_GREEN_DEEP)

    def _on_row_inline_edit(self, idx: int, val: str):
        if idx >= len(self.current_groups):
            return
        next_gs = list(self.current_groups)
        next_gs[idx] = val
        joined_raw = "\n".join(next_gs)
        self._set_raw_input(joined_raw)
        self._sync_cfg()
        parsed, _ = split_input_text(joined_raw, self.cfg)
        self.items = align_groups(parsed, self.cfg, force=False)
        if len(parsed) == len(next_gs):
            self.current_groups = next_gs
            self._refresh_row_badges()
        self._render_result_and_preview()
        self._schedule_save()

    def _on_row_blur(self, val: str):
        if any(ch.isspace() or ch in "\u200b\ufeff" for ch in val) or (
            line_width(val, self.cfg) > self.cfg.cap + 0.01 and self.cfg.auto_split
        ):
            self.recompute(rebuild_rows=True)

    def _render_result_and_preview(self):
        result_str = "".join(it.text for it in self.items)
        self.result_text.configure(state="normal")
        self.result_text.delete("1.0", "end")
        self.result_text.insert("1.0", result_str)

        for w in self.pv_scroll.inner.winfo_children():
            w.destroy()

        if not result_str:
            self.lbl_pv_status.configure(text="输入内容后这里会模拟游戏内 97px 真实折行", fg=C_MUTED)
            return

        rows, all_ok = verify_preview(self.items, result_str, self.cfg)
        if all_ok:
            self.lbl_pv_status.configure(
                text=f"✓ 折行验证通过：{len(self.items)} 条 = 游戏内 {len(rows)} 行，不串行",
                fg=C_OK_FG,
            )
        else:
            self.lbl_pv_status.configure(
                text=f"⚠ 折行不一致：输入 {len(self.items)} 条，实际折成 {len(rows)} 行（标红处串行/溢出）",
                fg=C_ERR_FG,
            )

        cap = self.cfg.cap
        for idx, r in enumerate(rows):
            bg = "#ffffff" if r.matched else C_ERR_BG
            bd = "#e2eee8" if r.matched else "#f1bcc3"
            bar_col = C_GREEN if r.matched else C_ERR_FG

            rf = tk.Frame(self.pv_scroll.inner, bg=bg, highlightthickness=1, highlightbackground=bd)
            rf.pack(fill="x", padx=6, pady=3)
            tk.Label(rf, text=str(idx + 1), width=2, bg=bg, fg=C_MUTED, font=("Consolas", 9)).pack(
                side="left", padx=(6, 4), pady=4
            )
            tk.Label(
                rf, text=r.visible, bg=bg, fg=C_GREEN_DEEP if r.matched else C_ERR_FG, font=("Microsoft YaHei UI", 10), anchor="w"
            ).pack(side="left", fill="x", expand=True, padx=2, pady=4)

            right = tk.Frame(rf, bg=bg)
            right.pack(side="right", padx=6)
            bar_bg = tk.Canvas(right, width=54, height=7, bg="#e6f0eb", highlightthickness=0, bd=0)
            bar_bg.pack(side="left", padx=(0, 6))
            fill_w = min(54, max(2, int(round((r.width / cap) * 54)))) if cap > 0 else 54
            bar_bg.create_rectangle(0, 0, fill_w, 7, fill=bar_col, width=0)
            tk.Label(
                right, text=f"{fmt_w(r.width)}/{fmt_w(cap)}px", width=10, anchor="e", bg=bg, fg=C_MUTED, font=("Consolas", 8)
            ).pack(side="left")

    # ---------- 行操作 & 工具栏 ----------
    def _write_groups(self, gs: List[str]):
        cleaned = [s for s in gs if s.strip()]
        self._set_raw_input("\n".join(cleaned))
        self.recompute(rebuild_rows=True)
        self._schedule_save()

    def _split_row(self, idx: int):
        gs = list(self.current_groups)
        if 0 <= idx < len(gs):
            parts = smart_split_overline(gs[idx], self.cfg)
            gs[idx : idx + 1] = parts
            self._write_groups(gs)

    def _move_row(self, idx: int, delta: int):
        gs = list(self.current_groups)
        to = idx + delta
        if 0 <= idx < len(gs) and 0 <= to < len(gs):
            gs[idx], gs[to] = gs[to], gs[idx]
            self._write_groups(gs)

    def _move_to_end(self, idx: int):
        gs = list(self.current_groups)
        if 0 <= idx < len(gs) - 1:
            item = gs.pop(idx)
            gs.append(item)
            self._write_groups(gs)

    def _join_prev(self, idx: int):
        gs = list(self.current_groups)
        if 0 < idx < len(gs):
            gs[idx - 1] = gs[idx - 1] + gs[idx]
            gs.pop(idx)
            self._write_groups(gs)

    def _delete_row(self, idx: int):
        gs = list(self.current_groups)
        if 0 <= idx < len(gs):
            gs.pop(idx)
            self._write_groups(gs)

    def add_new_row(self):
        v = self.add_entry.get().strip()
        if not v:
            return
        self.add_entry.delete(0, "end")
        gs = list(self.current_groups)
        gs.append(v)
        self._write_groups(gs)

    def expand_to_lines(self):
        self._sync_cfg()
        aligned = align_groups(self.current_groups, self.cfg, force=True)
        out = [self.current_groups[i] if r.status == "over" else r.text for i, r in enumerate(aligned)]
        self._write_groups(out)
        self._toast("✅ 已展开成逐行并写回输入框", C_OK_FG)

    def do_strip_emojis(self):
        self._sync_cfg()
        raw = self._get_raw_input()
        out, emo_cnt, sym_cnt = strip_emojis_and_symbols(raw, self.cfg)
        if emo_cnt or sym_cnt:
            self._set_raw_input(out)
            self.recompute(rebuild_rows=True)
            self._schedule_save()
            self._toast(f"已删掉 {emo_cnt} 个表情和 {sym_cnt} 个符号（已按行保留正文和 #Y）", C_BLUE_FG)
        else:
            self._toast("没找到表情码或多余符号", C_MUTED)

    def do_clean_emojis(self):
        raw = self._get_raw_input()
        out = clean_emoji_runs(raw)
        self._set_raw_input(out)
        self.recompute(rebuild_rows=True)
        self._schedule_save()
        self._toast("已把连续 2 个以上的表情压成 1 个", C_BLUE_FG)

    def do_clear(self):
        self._set_raw_input("")
        self.recompute(rebuild_rows=True)
        self._schedule_save()

    def copy_result(self):
        text = "".join(it.text for it in self.items)
        if not text:
            self._toast("成品还是空的，先输入几条喊话", C_ERR_FG)
            return
        self.root.clipboard_clear()
        self.root.clipboard_append(text)
        self.root.update_idletasks()
        self._toast("✅ 已复制到剪贴板，直接进游戏 Ctrl+V！", C_OK_FG)

    def _toast(self, msg: str, color: str = C_OK_FG):
        self.lbl_toast.configure(text=msg, fg=color)
        if self._toast_after:
            self.root.after_cancel(self._toast_after)
        self._toast_after = self.root.after(2800, lambda: self.lbl_toast.configure(text="准备就绪", fg=C_MUTED))

    # ---------- 方案持久化 ----------
    def _refresh_preset_combo(self):
        names = list(self.presets.keys())
        self.preset_combo["values"] = names
        if self.var_preset.get() not in names:
            self.var_preset.set(names[0] if names else "")

    def _save_preset(self):
        raw = self._get_raw_input().strip()
        if not raw:
            messagebox.showinfo("提示", "输入框是空的，先写好喊话再保存方案。")
            return
        default_name = self.var_preset.get() or f"喊话方案{len(self.presets) + 1}"
        name = simpledialog.askstring("保存喊话方案", "给这条喊话起个名字：", initialvalue=default_name, parent=self.root)
        if not name or not name.strip():
            return
        name = name.strip()
        self.presets[name] = raw
        self.var_preset.set(name)
        self._refresh_preset_combo()
        self._save_state_now()
        self._toast(f"✅ 已保存方案「{name}」", C_OK_FG)

    def _delete_preset(self):
        name = self.var_preset.get()
        if not name or name not in self.presets:
            return
        if not messagebox.askyesno("删除方案", f"确认删除常用方案「{name}」吗？", parent=self.root):
            return
        del self.presets[name]
        self.var_preset.set("")
        self._refresh_preset_combo()
        self._save_state_now()
        self._toast(f"已删除方案「{name}」", C_MUTED)

    def _on_select_preset(self, _event=None):
        name = self.var_preset.get()
        if name in self.presets:
            self._set_raw_input(self.presets[name])
            self.recompute(rebuild_rows=True)
            self._schedule_save()
            self._toast(f"已切换方案「{name}」", C_BLUE_FG)

    def _schedule_save(self):
        if self._save_after:
            self.root.after_cancel(self._save_after)
        self._save_after = self.root.after(400, self._save_state_now)

    def _save_state_now(self):
        self._save_after = None
        data = {
            "last_input": self._get_raw_input(),
            "topmost": bool(self.var_topmost.get()),
            "auto_split": bool(self.var_auto_split.get()),
            "style": self.var_style.get(),
            "custom_fill": self.var_custom.get(),
            "max_emoji": int(self.var_max_emoji.get()),
            "fill_pos": self.var_fill_pos.get(),
            "cal": {k: v.get() for k, v in self.cal_vars.items()},
            "presets": self.presets,
        }
        try:
            STATE_FILE.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
        except OSError:
            pass

    def _load_state(self):
        if not STATE_FILE.exists():
            self.presets = {"默认收货喊话": DEFAULT_SAMPLE}
            self.var_preset.set("默认收货喊话")
            self._refresh_preset_combo()
            self._set_raw_input(DEFAULT_SAMPLE)
            return
        try:
            data = json.loads(STATE_FILE.read_text(encoding="utf-8"))
        except Exception:
            self._set_raw_input(DEFAULT_SAMPLE)
            return

        self.var_topmost.set(bool(data.get("topmost", False)))
        self.root.attributes("-topmost", bool(self.var_topmost.get()))
        self.var_auto_split.set(bool(data.get("auto_split", True)))
        self.var_style.set(str(data.get("style", "space")))
        self.var_custom.set(str(data.get("custom_fill", "-")))
        self.var_max_emoji.set(int(data.get("max_emoji", 1)))
        self.var_fill_pos.set(str(data.get("fill_pos", "smart")))
        cal = data.get("cal") or {}
        for k, var in self.cal_vars.items():
            if k in cal:
                var.set(str(cal[k]))
        self.presets = dict(data.get("presets") or {})
        self._refresh_preset_combo()
        last_in = data.get("last_input")
        self._set_raw_input(last_in if isinstance(last_in, str) else DEFAULT_SAMPLE)

    def _on_close(self):
        self._save_state_now()
        self.root.destroy()

    def run(self):
        self.root.mainloop()


if __name__ == "__main__":
    ChatAlignerApp().run()
