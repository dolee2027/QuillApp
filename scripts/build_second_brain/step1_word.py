# -*- coding: utf-8 -*-
"""step1_word：Word（.docx）版读书笔记 → 原子 md + assets_pool（pandoc AST 解析）。

使用 pandoc 的 docx reader（能还原 WPS/Word 的多级编号、起始序号与 `1)`/`a)` 等编号格式，
即使 docx 的 numbering.xml 中存在未定义的 numId）。

映射规则（尽量贴近 Word 中看到的排版）：
- Header → 标题；笔记边界行（第一部分/书札N/书目N/书目：日期《书名》/NOTE/书名）切一条笔记，
  同时把边界行原文写入正文首行 `## 标题原文`（侧栏标题仍是书名）；
- OrderedList → 保留原文编号文本 + 前导全角空格缩进：
  `1. `（一级，不缩进）、`1) `（二级，缩进 1 个全角空格）、`a) `（三级，缩进 2 个全角空格）；
- BulletList / 孤立符号段（❖ 等）→ `- 内容`（Quill 无序列表）；
- 图片按文档顺序从 docx 的 word/media 提取到 assets_pool（MD5 去重；EMF/WMF 跳过）；
- 目录（TOC-Heading 与内部链接段落）跳过；表格按行转 `a ｜ b ｜ c` 正文段；
- frontmatter 带 `numbering: "preserve"`：step3 打包时保留编号文本，不转成自动编号列表。
"""

import glob
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import zipfile
from collections import Counter
from datetime import date, timedelta

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C

from word_ast import (
    PANDOC,
    RE_CJK,
    SYMBOL_ONLY_RE,
    LEAD_SYMBOL_RE,
    number_prefix,
    ordered_level_and_delim,
    inline_to_text,
    has_internal_link,
    blocks_text,
    table_rows,
)


def safe_filename(s, maxlen=60):
    s = re.sub(r'[\\/:*?"<>|\r\n\t]', "_", s).strip().strip(".")
    return s[:maxlen] or "未命名"


def extract_book_title(raw):
    m = re.search(r"《(.+?)》", raw)
    if m:
        return m.group(1).strip()
    t = C.RE_TRAIL_DOTS.sub("", C.RE_TRAIL_DATE.sub("", raw)).strip()
    t = re.sub(r"^\d{4}\s*[-年./]?\s*\d{0,2}\s*[-月./]?\s*\d{0,2}\s*日?\s*", "", t).strip()
    return t or "读书笔记"


def date_from_text(text):
    m = C.RE_DATE_IN_TITLE.search(text)
    if m:
        return f"{m.group(1)}-{int(m.group(2)):02d}-{int(m.group(3)):02d}"
    return None


def main():
    if os.path.isdir(C.ATOMIC_DIR):
        shutil.rmtree(C.ATOMIC_DIR)
    os.makedirs(C.ATOMIC_DIR, exist_ok=True)
    os.makedirs(C.ASSETS_POOL, exist_ok=True)
    seen_hash = {}

    docx_files = sorted(glob.glob(os.path.join(C.WORD_DIR, "*.docx")))
    warnings = []
    report_rows = []
    stats = Counter()
    img_counter = 0

    for path in docx_files:
        name = os.path.basename(path)
        m = C.RE_VOLUME.match(name)
        if not m:
            warnings.append(f"文件名无编号前缀，跳过：{name}")
            continue
        vol = m.group(1)
        year_label = C.YEAR_LABEL.get(vol, f"第{vol}册")
        base_year = C.YEAR_BASE.get(vol, 2015)

        try:
            proc = subprocess.run([PANDOC, "-f", "docx", "-t", "json", "--wrap=none", path],
                                  capture_output=True, check=True)
            ast = json.loads(proc.stdout.decode("utf-8"))
        except Exception as e:
            warnings.append(f"{name}: pandoc 解析失败：{e}")
            continue
        blocks = ast.get("blocks", [])
        zipf = zipfile.ZipFile(path)

        items = []          # dict(kind: 'h1'|'h2'|'h3'|'t'|'l'|'img', text, owner)
        notes = []
        part = None
        owner = 0
        seq = 0
        pending_bullet = False
        heading_count = Counter()

        def emit(kind, text):
            if owner > 0 and text:
                items.append({"kind": kind, "text": text, "owner": owner})

        def save_image(src):
            nonlocal img_counter
            if not src:
                return None
            base = src[len("media/"):] if src.startswith("media/") else os.path.basename(src)
            member = "word/media/" + base
            try:
                blob = zipf.read(member)
            except KeyError:
                warnings.append(f"{name}: 图片缺失 {member}")
                return None
            ext = os.path.splitext(base)[1].lower()
            if ext in (".emf", ".wmf"):
                warnings.append(f"{name}: 跳过矢量图 {base}")
                return None
            img_counter += 1
            h = hashlib.md5(blob).hexdigest()
            if h in seen_hash:
                return seen_hash[h]
            fname = f"img_w{vol}_{img_counter:03d}{ext}"
            with open(os.path.join(C.ASSETS_POOL, fname), "wb") as fh:
                fh.write(blob)
            seen_hash[h] = fname
            stats["images"] += 1
            return fname

        def emit_images(srcs):
            for src in srcs:
                fname = save_image(src)
                if fname:
                    emit("img", fname)

        def new_note(kind, title, no="", derive=False, heading=""):
            nonlocal owner, seq, part, pending_bullet
            seq += 1
            owner = seq
            pending_bullet = False
            note = dict(seq=seq, kind=kind, no=no, title=title, part=part,
                        heading=heading or title, derive=derive)
            notes.append(note)
            return note

        def handle_heading(text, level):
            nonlocal part, pending_bullet
            if not text:
                return
            if owner == 0 and text in ("目 录", "目录"):
                return
            mp = C.RE_PART.match(text)
            if mp:
                part = (mp.group(1) or "").strip()
                pending_bullet = False
                return
            # 标题沿用原文（保留「书目17：」「NOTE：」等编号前缀，侧栏按原文有序排列）；
            # 只去掉尾部点线/日期噪声。
            clean_title = C.RE_TRAIL_DOTS.sub("", C.RE_TRAIL_DATE.sub("", text)).strip() or text
            mb = C.RE_BOOK.match(text)
            if mb:
                new_note("book", clean_title, no=mb.group(1), heading=text)
                return
            mwb = C.RE_WORD_BOOK.match(text)
            if mwb:
                new_note("book", clean_title, heading=text)
                return
            mn = C.RE_NOTE.match(text)
            if mn:
                title = clean_title
                if not RE_CJK.search(title):
                    d = date_from_text(title)
                    title = f"NOTE {d}（主题缺失）" if d else "NOTE（主题缺失）"
                new_note("note", title, no=mn.group(1) or "", heading=text)
                return
            mtl = C.RE_TITLE_LINE.match(text)
            if mtl and owner == 0:
                new_note("book", clean_title, derive=True, heading=text)
                return
            if owner == 0:
                return
            pending_bullet = False
            emit(f"h{min(max(level, 1), 3)}", text)
            heading_count[min(max(level, 1), 3)] += 1

        def handle_paragraph(inlines):
            nonlocal pending_bullet
            if owner == 0 and has_internal_link(inlines):
                return
            images = []
            text = inline_to_text(inlines, images).replace("\u00A0", " ").replace("\n", " ").strip()
            if not text and not images:
                return
            # 08 册等自定义标题样式（文章标题1）被 pandoc 视为普通段：仍按文本识别边界
            if text and len(text) <= 80 and (
                C.RE_PART.match(text)
                or C.RE_BOOK.match(text)
                or C.RE_WORD_BOOK.match(text)
                or C.RE_NOTE.match(text)
                or (C.RE_TITLE_LINE.match(text) and owner == 0)
            ):
                handle_heading(text, 1)
                emit_images(images)
                return
            if text and re.fullmatch(r"([-_=*~/\\|.])\1{5,}", text):
                stats["divider_skipped"] += 1
                for src in images:
                    fname = save_image(src)
                    if fname:
                        emit("img", fname)
                return
            if text and SYMBOL_ONLY_RE.match(text) and not images:
                pending_bullet = True
                return
            if pending_bullet:
                pending_bullet = False
                body = LEAD_SYMBOL_RE.sub("", text, count=1).strip() if LEAD_SYMBOL_RE.match(text) else text
                emit("l", f"- {body}")
                stats["bullet_merge"] += 1
            elif text and LEAD_SYMBOL_RE.match(text) and len(text) > 1:
                emit("l", f"- {LEAD_SYMBOL_RE.sub('', text, count=1).strip()}")
                stats["list_bullet"] += 1
            elif text:
                emit("t", text)
                stats["paragraphs"] += 1
            emit_images(images)

        def handle_block(block, base_level=0):
            t = block.get("t")
            c = block.get("c")
            if t == "Header":
                level, attr, inlines = c
                classes = attr[1] if isinstance(attr, list) and len(attr) > 1 else []
                if "TOC-Heading" in classes:
                    return
                text = inline_to_text(inlines).strip()
                for cl in classes:
                    mm = re.match(r"文章标题\s*([1-6])", cl)
                    if mm:
                        level = min(int(mm.group(1)), 3)
                handle_heading(text, level)
            elif t in ("Para", "Plain"):
                handle_paragraph(c)
            elif t == "OrderedList":
                attr, list_items = c
                start = attr[0] if isinstance(attr[0], int) else 1
                style = attr[1].get("t") if isinstance(attr[1], dict) else "Decimal"
                delim = attr[2].get("t") if isinstance(attr[2], dict) else "Period"
                level = ordered_level_and_delim(style, delim) + base_level
                num = start
                for item in list_items:
                    first = True
                    for sub in item:
                        st = sub.get("t")
                        sc = sub.get("c")
                        if st in ("Para", "Plain"):
                            images = []
                            text = inline_to_text(sc, images).replace("\u00A0", " ").replace("\n", " ").strip()
                            if text:
                                prefix = "　" * level + (number_prefix(num, style, delim) if first else "")
                                emit("t", prefix + text)
                                stats["list_ordered"] += 1
                                first = False
                                emit_images(images)
                        elif st in ("BulletList", "OrderedList"):
                            handle_block(sub, base_level=level + 1)
                        elif st == "BlockQuote":
                            for sb in sc:
                                handle_block(sb, base_level=level + 1)
                    num += 1
            elif t == "BulletList":
                for item in c:
                    for sub in item:
                        st = sub.get("t")
                        sc = sub.get("c")
                        if st in ("Para", "Plain"):
                            images = []
                            text = inline_to_text(sc, images).replace("\u00A0", " ").replace("\n", " ").strip()
                            if text:
                                emit("l", f"- {text}")
                                stats["list_bullet"] += 1
                            emit_images(images)
                        elif st in ("BulletList", "OrderedList"):
                            handle_block(sub, base_level=base_level + 1)
                        elif st == "BlockQuote":
                            for sb in sc:
                                handle_block(sb, base_level=base_level + 1)
            elif t == "BlockQuote":
                for sub in c:
                    handle_block(sub, base_level=base_level)
            elif t == "Table":
                for row in table_rows(block):
                    emit("t", row)
                    stats["table_rows"] += 1
            elif t == "Div":
                for sub in c[1]:
                    handle_block(sub, base_level=base_level)
            elif t == "Figure":
                for sub in c[2]:
                    handle_block(sub, base_level=base_level)
            elif t == "LineBlock":
                text = " ".join(inline_to_text(line) for line in c).strip()
                if text:
                    emit("t", text)
            # HorizontalRule / RawBlock / DefinitionList 等忽略

        for block in blocks:
            handle_block(block)

        bodies = {n["seq"]: [] for n in notes}
        for it in items:
            ow = it["owner"]
            if ow not in bodies:
                continue
            kind, text = it["kind"], it["text"]
            if kind == "img":
                bodies[ow].append(f"![图](../../../assets_pool/{text})")
            elif kind.startswith("h"):
                bodies[ow].append("#" * (int(kind[1]) + 1) + " " + text)
            else:
                bodies[ow].append(text)

        for n in notes:
            lines = [x for x in bodies[n["seq"]] if x.strip()]
            # 正文首行补回边界标题（与 Word 原文一致；侧栏标题仍是书名）
            if n.get("heading"):
                lines.insert(0, "## " + n["heading"])
            if n.get("derive") and not n.get("title"):
                author_m = re.search(r"作者\s*[:：]\s*(.+)", "\n".join(lines[:12]))
                n["title"] = f"读书笔记（{author_m.group(1).strip()[:24]}）" if author_m else f"读书笔记（第{n['seq']}篇）"
            init_cat = C.PART_MAP.get(n["part"], C.CAT_PENDING)
            folder = f"{year_label}/{init_cat}"
            note_id = f"note_w{vol}_{n['seq']:03d}"
            created = (date(base_year, 1, 1) + timedelta(days=n["seq"] - 1)).isoformat() + "T09:00:00Z"
            body_text = "\n\n".join(lines)
            fm = [
                f'id: "{note_id}"',
                'type: "reading_note"' if n["kind"] == "book" else 'type: "note"',
                f'project: "{C.RESEARCH_ID}"',
                f'folder: "{folder}"',
                f'title: "{n["title"]}"',
                f'book: "{n["title"] if n["kind"] == "book" else ""}"',
                'author: ""',
                'page: ""',
                f'source: "读书笔记 Word 版 第{vol}册（{year_label}）"',
                f'created: "{created}"',
                'tags: "[]"',
                f'part: "{n["part"] or ""}"',
                'numbering: "preserve"',
            ]
            content = "---\n" + "\n".join(fm) + "\n---\n\n## 正文\n\n" + body_text + "\n"
            fname = f"{n['seq']:03d}-{safe_filename(n['title'])}.md"
            out_dir = os.path.join(C.ATOMIC_DIR, year_label, init_cat)
            os.makedirs(out_dir, exist_ok=True)
            with open(os.path.join(out_dir, fname), "w", encoding="utf-8") as f:
                f.write(content)

        report_rows.append((vol, name, len(notes), sum(len("\n\n".join([x for x in bodies[n["seq"]] if x.strip()]))
                                                           for n in notes), heading_count[1], heading_count[2], heading_count[3]))
        print(f"[{vol}] {name}: {len(notes)} 条笔记, 字符 {report_rows[-1][3]}")
        zipf.close()

    lines = ["# Word 版提取报告\n",
             "来源：`读书笔记/读书笔记word版/`；pandoc AST 解析，输出与 step1（PDF）同构的原子笔记。\n",
             "| 册 | 文件 | 笔记数 | 正文字符 | 标题1 | 标题2 | 标题3 |",
             "|---|---|---|---|---|---|---|"]
    for row in report_rows:
        lines.append("| " + " | ".join(str(x) for x in row) + " |")
    lines.append(f"\n合计 **{sum(r[2] for r in report_rows)}** 条原子笔记；图片池新增 "
                 f"{stats['images']} 张（去重后 {len(seen_hash)} 张）。")
    lines.append("\n## 提取统计\n")
    lines.append(f"- 正文段落：{stats['paragraphs']}")
    lines.append(f"- 无序列表项：{stats['list_bullet']}（含孤立符号并入 {stats['bullet_merge']}）")
    lines.append(f"- 有序列表项（保留编号文本）：{stats['list_ordered']}")
    lines.append(f"- 表格行：{stats['table_rows']}")
    lines.append(f"- 跳过分隔线：{stats['divider_skipped']}")
    if warnings:
        lines.append("\n## 警告\n")
        lines.extend(f"- {w}" for w in warnings[:50])
    with open(os.path.join(C.REPORT_DIR, "Word提取报告.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"合计 {sum(r[2] for r in report_rows)} 条原子笔记；图片 {stats['images']} 张。报告：外脑构建/Word提取报告.md")
    print("统计：", dict(stats))


if __name__ == "__main__":
    main()
