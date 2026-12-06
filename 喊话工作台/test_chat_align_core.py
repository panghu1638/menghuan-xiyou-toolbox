# -*- coding: utf-8 -*-
import unittest

from chat_align_core import (
    AlignConfig,
    align_groups,
    align_line,
    auto_split,
    clean_emoji_runs,
    smart_split_overline,
    split_input_text,
    strip_all_emojis,
    strip_emojis_and_symbols,
    verify_preview,
)


class TestChatAlignCore(unittest.TestCase):
    def test_game_aligned_six_lines_roundtrip(self):
        cfg = AlignConfig()
        sample = "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32免打武器灵饰"
        groups, _ = split_input_text(sample, cfg)
        self.assertEqual(
            groups,
            [
                "#Y收4级家具=25w",
                "未开图纸==也来",
                "收大丸子=74W=",
                "收神兽诞=148W",
                "收神兜兜==#32",
                "免打武器灵饰",
            ],
        )
        aligned = align_groups(groups, cfg)
        self.assertEqual([r.status for r in aligned], ["safe", "safe", "safe", "safe", "safe", "end"])
        self.assertEqual([r.text for r in aligned], groups)
        self.assertEqual(aligned[4].orig, 90.0)

        joined = "".join(r.text for r in aligned)
        rows, ok = verify_preview(aligned, joined, cfg)
        self.assertTrue(ok)
        self.assertEqual(len(rows), 6)
        roundtrip, _ = split_input_text(joined, cfg)
        self.assertEqual(roundtrip, groups)

    def test_overline_smart_split_and_dominant_symbol(self):
        cfg = AlignConfig(style="mix")
        sample = (
            " #Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W "
            "收神兜兜==#32 狗托幸运丸买多可退 免打武器灵饰 "
        )
        groups, stats = split_input_text(sample, cfg)
        self.assertEqual(stats["smart_splits"], 1)
        self.assertEqual(
            groups,
            [
                "#Y收4级家具=25w",
                "未开图纸==也来",
                "收大丸子=74W=",
                "收神兽诞=148W",
                "收神兜兜==#32",
                "狗托幸运丸",
                "买多可退",
                "免打武器灵饰",
            ],
        )
        aligned = align_groups(groups, cfg)
        self.assertFalse(any(r.status == "over" for r in aligned))
        self.assertEqual(aligned[5].text, "狗托幸运丸#32")
        self.assertEqual(aligned[6].text, "买多可退==#32")
        self.assertEqual(aligned[7].text, "免打武器灵饰")

        joined = "".join(r.text for r in aligned)
        rows, ok = verify_preview(aligned, joined, cfg)
        self.assertTrue(ok)
        self.assertEqual(len(rows), 8)

    def test_trailing_emoji_digit_guard_only_before_digit(self):
        cfg = AlignConfig(style="mix")
        before_cn = align_line("收神兜兜==#32", cfg, next_raw="免打武器灵饰", default_sym="=")
        self.assertEqual(before_cn.text, "收神兜兜==#32")
        self.assertEqual(before_cn.status, "safe")
        self.assertEqual(before_cn.orig, 90.0)

        before_digit = align_line("收神兜兜==#32", cfg, next_raw="140灵饰=380W", default_sym="=")
        self.assertEqual(before_digit.text, "收神兜兜==#32=")
        self.assertEqual(before_digit.status, "padded")
        self.assertEqual(before_digit.orig, 90.0)

    def test_over_line_preserves_original_symbols_and_spaces_split(self):
        cfg = AlignConfig()
        long_raw = "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W"
        over = align_line(long_raw, cfg, next_raw="收神兜兜==#32")
        self.assertEqual(over.status, "over")
        self.assertEqual(over.text, long_raw)

        spaced_groups, _ = split_input_text("狗托幸运丸　买多可退 免打武器灵饰", cfg)
        self.assertEqual(spaced_groups, ["狗托幸运丸", "买多可退", "免打武器灵饰"])

    def test_smart_split_phrases_and_demo(self):
        cfg = AlignConfig()
        self.assertEqual(smart_split_overline("狗托幸运丸买多可退", cfg), ["狗托幸运丸", "买多可退"])
        self.assertEqual(smart_split_overline("120灵饰250W140灵饰380W", cfg), ["120灵饰250W", "140灵饰380W"])
        self.assertEqual(smart_split_overline("免费打造强化武器灵饰一条龙", cfg), ["免费打造强化", "武器灵饰", "一条龙"])

        demo_raw = (
            "#Y10W收死亡幽灵4级老家具20W-图纸也来#32#32-收60灵饰=55W-80灵饰--85W--"
            "120灵饰--250W140灵饰--380W垃圾玉魄100W-#32#32#32#32#32#32-小丸子=14.5W-"
            "大丸子73W#32#32神兽诞145W=-="
        )
        demo_parts, _ = auto_split(clean_emoji_runs(demo_raw), cfg)
        self.assertEqual(
            demo_parts,
            [
                "#Y10W收死亡幽灵",
                "4级老家具20W-",
                "图纸也来#32-",
                "收60灵饰=55W-",
                "80灵饰--85W--",
                "120灵饰--250W",
                "140灵饰--380W",
                "垃圾玉魄100W-",
                "小丸子=14.5W-",
                "大丸子73W#32",
                "神兽诞145W=-=",
            ],
        )

        cleaned, cnt = strip_all_emojis("#Y收神兜兜==#32140灵饰")
        self.assertEqual(cnt, 1)
        self.assertEqual(cleaned, "#Y收神兜兜==140灵饰")

    def test_strip_emojis_and_symbols_preserves_lines_color_and_decimal(self):
        cfg = AlignConfig()
        sample = "#Y收4级家具=25w未开图纸==也来收大丸子=74W=收神兽诞=148W 收神兜兜==#32免打武器灵饰"
        out, emo_cnt, sym_cnt = strip_emojis_and_symbols(sample, cfg)
        self.assertEqual(emo_cnt, 1)
        self.assertEqual(sym_cnt, 8)
        self.assertEqual(
            out,
            "\n".join([
                "#Y收4级家具25w",
                "未开图纸也来",
                "收大丸子74W",
                "收神兽诞148W",
                "收神兜兜",
                "免打武器灵饰",
            ]),
        )
        dec_out, _, _ = strip_emojis_and_symbols("#c008000小丸子==14.5W-#32", cfg)
        self.assertEqual(dec_out, "#c008000小丸子14.5W")

    def test_space_style_tail_padding_and_floor_split(self):
        cfg = AlignConfig()
        self.assertEqual(cfg.style, "space")
        self.assertEqual(smart_split_overline("豪宅绝美地板现货齐全", cfg), ["豪宅绝美地板", "现货齐全"])
        lines = [
            "#Y收4级家具25w",
            "未开图纸也来",
            "收大丸子74W",
            "收神兽诞148W",
            "高价收神兜兜",
            "免打武器灵饰",
        ]
        aligned = align_groups(lines, cfg)
        self.assertEqual(aligned[0].text, "#Y收4级家具25w ")
        self.assertEqual(aligned[2].text, "收大丸子74W  ")
        self.assertEqual(aligned[-1].text, "免打武器灵饰")
        joined = "".join(r.text for r in aligned)
        roundtrip, _ = split_input_text(joined, cfg)
        self.assertEqual(roundtrip, lines)


if __name__ == "__main__":
    unittest.main()
