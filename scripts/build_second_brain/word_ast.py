# -*- coding: utf-8 -*-
"""Word（.docx）解析与转换的公共模块。

被两条流程复用：
1. `step1_word.py`：把读书笔记 Word 拆成原子笔记并带 frontmatter；
2. `.codebuddy/skills/word-to-md`：把任意文件夹里的 Word 逐篇转成 Markdown。

共用同一套 pandoc AST 解析与排版还原规则：
- Header / 自定义「文章标题N」→ 标题层级；
- OrderedList → 保留原文编号文本 + 前导全角空格缩进
  （`1. ` 一级、`1) ` 二级缩进 1 个全角空格、`a) ` 三级缩进 2 个全角空格）；
- BulletList / 孤立符号段（❖ 等）→ `- 内容`；
- 图片从 docx 的 word/media 提取（MD5 去重，EMF/WMF 跳过）；
- 目录（TOC-Heading 与内部链接段落）跳过；表格按行转 `a ｜ b ｜ c`。
"""

import hashlib
import json
import os
import re
import shutil
import subprocess
import zipfile
from collections import Counter

import config as C

PANDOC = shutil.which("pandoc") or "/opt/homebrew/bin/pandoc"
RE_CJK = re.compile(r"[\u4e00-\u9fff]")
SYMBOL_ONLY_RE = re.compile(r"^[\s\uF000-\uF0FF⁃❖•§¡¿●○■□▯▪◦·–—]+$")
LEAD_SYMBOL_RE = re.compile(r"^[\s\uF000-\uF0FF❖⁃•§¡¿●○■□▯▪◦·]+")


def to_roman(n):
    vals = [(1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
            (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")]
    out = ""
    for v, s in vals:
        while n >= v:
            out += s
            n -= v
    return out


def number_prefix(n, style, delim):
    if style in ("LowerAlpha", "UpperAlpha"):
        s = chr(ord("a") + (n - 1) % 26)
        if style == "UpperAlpha":
            s = s.upper()
    elif style in ("LowerRoman", "UpperRoman"):
        s = to_roman(n)
        if style == "LowerRoman":
            s = s.lower()
    else:
        s = str(n)
    if delim == "OneParen":
        return f"{s}) "
    if delim == "TwoParens":
        return f"({s}) "
    return f"{s}. "


def ordered_level_and_delim(style, delim):
    """按编号样式推断层级缩进（全角空格数量）与文本前缀。"""
    if style in ("Decimal", "Example", "DefaultStyle"):
        level = 0 if delim in ("Period", "DefaultDelim") else 1
    elif style in ("LowerAlpha", "UpperAlpha"):
        level = 2
    elif style in ("LowerRoman", "UpperRoman"):
        level = 2
    else:
        level = 1
    return level


def inline_to_text(inlines, images=None):
    parts = []
    if not isinstance(inlines, list):
        return ""
    for node in inlines:
        if not isinstance(node, dict):
            continue
        t = node.get("t")
        c = node.get("c")
        if t == "Str":
            parts.append(c)
        elif t in ("Space", "SoftBreak", "LineBreak"):
            parts.append(" ")
        elif t == "Strong":
            s = inline_to_text(c, images)
            parts.append(f"**{s}**" if s.strip() else s)
        elif t in ("Emph", "Underline", "Strikeout", "Superscript", "Subscript", "SmallCaps"):
            s = inline_to_text(c, images)
            parts.append(f"*{s}*" if (t == "Emph" and s.strip()) else s)
        elif t == "Span":
            parts.append(inline_to_text(c[1], images))
        elif t == "Quoted":
            inner = inline_to_text(c[1], images)
            parts.append(("“" + inner + "”") if c[0].get("t") == "DoubleQuote" else ("‘" + inner + "’"))
        elif t in ("Code", "Math"):
            parts.append(c[1] if isinstance(c, list) and len(c) > 1 else str(c))
        elif t == "Link":
            text = inline_to_text(c[1], images)
            url = c[2][0] if c[2] else ""
            parts.append(text or (url if isinstance(url, str) else ""))
        elif t == "Image":
            src = c[2][0] if len(c) > 2 and c[2] else ""
            if images is not None and src:
                images.append(src)
        elif t == "Note":
            pass
        elif isinstance(c, list):
            parts.append(inline_to_text(c, images))
    return "".join(parts)


def has_internal_link(inlines):
    if not isinstance(inlines, list):
        return False
    for node in inlines:
        if not isinstance(node, dict):
            continue
        if node.get("t") == "Link":
            c = node.get("c")
            if isinstance(c, list) and len(c) > 2 and c[2] and isinstance(c[2][0], str) \
                    and c[2][0].startswith("#"):
                return True
        elif isinstance(node.get("c"), list) and has_internal_link(node["c"]):
            return True
    return False


def blocks_text(blocks):
    texts = []
    for b in blocks or []:
        t = b.get("t")
        c = b.get("c")
        if t in ("Para", "Plain"):
            texts.append(inline_to_text(c))
        elif t == "Header":
            texts.append(inline_to_text(c[2]))
        elif t == "OrderedList":
            for item in c[1]:
                texts.append(blocks_text(item))
        elif t == "BulletList":
            for item in c:
                texts.append(blocks_text(item))
    return " ".join(x for x in texts if x).strip()


def table_rows(table_block):
    c = table_block.get("c") or []
    if len(c) < 6:
        return []
    head, bodies, foot = c[3], c[4], c[5]

    def row_text(row):
        cells = []
        for cell in row[1]:
            txt = blocks_text(cell[4]).replace("\n", " ").strip()
            if txt:
                cells.append(txt)
        return " ｜ ".join(cells)

    rows = []
    for row in (head[1] if isinstance(head, list) and len(head) > 1 else []):
        rows.append(row_text(row))
    for body in (bodies or []):
        if isinstance(body, list) and len(body) >= 4:
            for row in list(body[2]) + list(body[3]):
                rows.append(row_text(row))
    for row in (foot[1] if isinstance(foot, list) and len(foot) > 1 else []):
        rows.append(row_text(row))
    return [r for r in rows if r]


class ImagePool:
    """把 docx 里的图片提取到输出目录，按内容 MD5 去重。"""

    def __init__(self, assets_dir, link_prefix="assets", seen_hash=None, counter=None):
        self.assets_dir = assets_dir
        self.link_prefix = link_prefix.rstrip("/")
        self.seen_hash = seen_hash if seen_hash is not None else {}
        # counter 用单元素列表，方便跨文件共享编号
        self.counter = counter if counter is not None else [0]
        os.makedirs(assets_dir, exist_ok=True)

    def save_from_docx(self, zipf, src, warnings):
        if not src:
            return None
        base = src[len("media/"):] if src.startswith("media/") else os.path.basename(src)
        member = "word/media/" + base
        try:
            blob = zipf.read(member)
        except KeyError:
            warnings.append(f"图片缺失 {member}")
            return None
        ext = os.path.splitext(base)[1].lower()
        if ext in (".emf", ".wmf"):
            warnings.append(f"跳过矢量图 {base}")
            return None
        h = hashlib.md5(blob).hexdigest()
        if h in self.seen_hash:
            return self.seen_hash[h]
        self.counter[0] += 1
        fname = f"img_{self.counter[0]:03d}{ext}"
        with open(os.path.join(self.assets_dir, fname), "wb") as fh:
            fh.write(blob)
        self.seen_hash[h] = fname
        return fname

    def link(self, fname):
        return f"{self.link_prefix}/{fname}"


def parse_docx(path):
    """用 pandoc 把 docx 解析成 JSON AST（保留编号层级与样式）。"""
    proc = subprocess.run([PANDOC, "-f", "docx", "-t", "json", "--wrap=none", path],
                          capture_output=True, check=True)
    return json.loads(proc.stdout.decode("utf-8"))


def convert_docx_to_markdown(path, image_pool, warnings=None, stats=None):
    """把一个 .docx 转成单篇 Markdown 文本。

    保留标题层级、编号缩进（1. / 　1) / 　　a)）、无序列表、表格行与图片；
    目录与分隔线装饰跳过。返回 Markdown 字符串。
    """
    warnings = warnings if warnings is not None else []
    stats = stats if stats is not None else Counter()
    ast = parse_docx(path)
    blocks = ast.get("blocks", [])
    doc_name = os.path.basename(path)
    out = []
    state = {"started": False, "pending_bullet": False, "in_toc": False, "seen_heading": False}

    def emit(block_text):
        if not block_text or not block_text.strip():
            return
        out.append(block_text)
        state["started"] = True

    def save_image(zipf, src):
        fname = image_pool.save_from_docx(zipf, src, warnings)
        if fname:
            stats["images"] += 1
        return fname

    def emit_images(zipf, srcs):
        for src in srcs:
            fname = save_image(zipf, src)
            if fname:
                out.append(f"![图]({image_pool.link(fname)})")
                state["started"] = True

    def handle_paragraph(inlines, zipf):
        pending_bullet = state["pending_bullet"]
        images = []
        text = inline_to_text(inlines, images).replace("\u00A0", " ").replace("\n", " ").strip()
        if not text and not images:
            return
        if has_internal_link(inlines) and (
            re.search(r"\d+\s*$", text) or not state["seen_heading"]
        ):
            # 目录条目：带内部跳转链接并以页码结尾，或正文首个标题之前的链接目录
            stats["toc_skipped"] += 1
            return
        if text and not images and len(text) <= 80 and (
            C.RE_PART.match(text) or C.RE_BOOK.match(text)
            or C.RE_WORD_BOOK.match(text) or C.RE_NOTE.match(text)
        ):
            # 部分 / 书目 / 书札 / NOTE 边界行：有些文档里它们是普通段而非标题样式
            emit("# " + text)
            state["seen_heading"] = True
            stats["heading_1"] += 1
            return
        if text and re.fullmatch(r"([-_=*~/\\|.])\1{5,}", text):
            stats["divider_skipped"] += 1
            emit_images(zipf, images)
            return
        if text and SYMBOL_ONLY_RE.match(text) and not images:
            state["pending_bullet"] = True
            return
        if pending_bullet:
            state["pending_bullet"] = False
            body = LEAD_SYMBOL_RE.sub("", text, count=1).strip() if LEAD_SYMBOL_RE.match(text) else text
            emit(f"- {body}")
            stats["bullet_merge"] += 1
        elif text and LEAD_SYMBOL_RE.match(text) and len(text) > 1:
            emit(f"- {LEAD_SYMBOL_RE.sub('', text, count=1).strip()}")
            stats["list_bullet"] += 1
        elif text:
            emit(text)
            stats["paragraphs"] += 1
        emit_images(zipf, images)

    def handle_block(block, zipf, base_level=0):
        t = block.get("t")
        c = block.get("c")
        if state["in_toc"]:
            if t == "Header":
                state["in_toc"] = False
            elif t in ("Para", "Plain") and not has_internal_link(c):
                state["in_toc"] = False
            else:
                stats["toc_skipped"] += 1
                return
        if t == "Header":
            level, attr, inlines = c
            classes = attr[1] if isinstance(attr, list) and len(attr) > 1 else []
            text = inline_to_text(inlines).strip()
            if "TOC-Heading" in classes or (not text.strip() and any("目" in cl for cl in classes)):
                state["in_toc"] = True
                return
            if not state["started"] and text in ("目 录", "目录"):
                state["in_toc"] = True
                return
            if not text:
                return
            for cl in classes:
                mm = re.match(r"文章标题\s*([1-6])", cl)
                if mm:
                    level = min(int(mm.group(1)), 6)
            level = min(max(int(level), 1), 6)
            emit("#" * level + " " + text)
            state["seen_heading"] = True
            stats[f"heading_{level}"] += 1
        elif t in ("Para", "Plain"):
            handle_paragraph(c, zipf)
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
                            emit(prefix + text)
                            stats["list_ordered"] += 1
                            first = False
                            emit_images(zipf, images)
                    elif st in ("BulletList", "OrderedList"):
                        handle_block(sub, zipf, base_level=level + 1)
                    elif st == "BlockQuote":
                        for sb in sc:
                            handle_block(sb, zipf, base_level=level + 1)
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
                            emit(f"- {text}")
                            stats["list_bullet"] += 1
                        emit_images(zipf, images)
                    elif st in ("BulletList", "OrderedList"):
                        handle_block(sub, zipf, base_level=base_level + 1)
                    elif st == "BlockQuote":
                        for sb in sc:
                            handle_block(sb, zipf, base_level=base_level + 1)
        elif t == "BlockQuote":
            for sub in c:
                handle_block(sub, zipf, base_level=base_level)
        elif t == "Table":
            for row in table_rows(block):
                emit(row)
                stats["table_rows"] += 1
        elif t == "Div":
            for sub in c[1]:
                handle_block(sub, zipf, base_level=base_level)
        elif t == "Figure":
            for sub in c[2]:
                handle_block(sub, zipf, base_level=base_level)
        elif t == "LineBlock":
            text = " ".join(inline_to_text(line) for line in c).strip()
            if text:
                emit(text)
        else:
            # HorizontalRule / RawBlock / DefinitionList 等忽略
            stats["skipped_blocks"] += 1

    try:
        with zipfile.ZipFile(path) as zipf:
            for block in blocks:
                try:
                    handle_block(block, zipf)
                except Exception as e:
                    warnings.append(f"{doc_name}: 解析内容块出错：{e}")
    except Exception as e:
        warnings.append(f"{doc_name}: 读取 docx 容器失败：{e}")

    return "\n\n".join(out) + ("\n" if out else "")
