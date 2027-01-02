# -*- coding: utf-8 -*-
"""step1：PDF → 原子 md（唯一中间产物）+ assets_pool 图片。

- 逐页提取文本（PyMuPDF），按「字号 + 行首缩进 + 句末标点」重建段落：
  · 孤立项目符号行（⁃/❖/•/私有区字符等）不单独成段，并入下一行成为列表项；
  · 上一行未以句末标点结束时，下一行视为续行合并（解决同缩进续行被切碎）；
  · 孤立编号行（「2.」单独一行）与下一行合并为有序列表项；行首双编号只留后一个；
  · 页眉页脚按页面顶部/底部坐标带过滤；
  · 乱码检测：无中文、无英文单词且符号密度高的行视为坏字体乱码，丢弃并写入乱码标题清单；
- 跳过封面与目录页；
- 按「书目N：」/「NOTE N：」边界切分成原子笔记；
- 提取内嵌图片到 assets_pool（按内容哈希去重、过滤小图）；
- 输出 提取报告.md（含乱码标题清单）。
"""

import hashlib
import os
import re
import sys
import unicodedata
from collections import Counter
from datetime import date, timedelta

import fitz  # PyMuPDF

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C

RE_CJK = re.compile(r"[\u4e00-\u9fff]")
RE_ENGLISH_WORD = re.compile(r"[A-Za-z]{3,}")
_GARBLE_CHARS = set(
    "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
    "¤¥¦§¨©ª«¬®¯°±²³´µ¶·¸¹º»¼½¾¿×÷"
)
_CHINESE_PUNCT = set("，。；：、！？（）《》“”‘’【】「」—…·")


def _is_weird_char(ch):
    """乱码统计：ASCII 标点，或非中文的符号/非拉丁大写字母数字的标点类字符。"""
    if ch.isascii():
        return not ch.isalnum() and not ch.isspace()
    if "\u4e00" <= ch <= "\u9fff" or ch in _CHINESE_PUNCT:
        return False
    cat = unicodedata.category(ch)
    return cat[0] in ("S", "P")


def safe_filename(s, maxlen=60):
    s = re.sub(r'[\\/:*?"<>|\r\n\t]', "_", s).strip().strip(".")
    return s[:maxlen] or "未命名"


def is_toc_page(page_text):
    lines = [l for l in page_text.splitlines() if l.strip()]
    if not lines:
        return False
    dotted = sum(1 for l in lines if C.RE_TOC_DOTS.search(l))
    head = "".join(lines[:2])
    return dotted >= 2 or ("目录" in head.replace(" ", "") and dotted >= 1)


def is_garbled(text):
    """判断是否为坏字体映射产生的乱码行：无中文/中文标点、无正常英文单词、符号密度高。"""
    t = text.strip()
    if not t:
        return False
    if C.RE_NOTE.match(t):
        return False  # NOTE 边界行（主题乱码由边界逻辑处理）
    if RE_CJK.search(t):
        return False
    if any(ch in "，。；：、！？（）《》“”‘’【】「」—…" for ch in t):
        return False  # 含中文标点的公式/英文混合行不是字体乱码
    words = RE_ENGLISH_WORD.findall(t)
    if len(words) >= 2:
        return False
    weird = sum(1 for ch in t if _is_weird_char(ch))
    if weird >= 3 and weird / len(t) >= 0.2:
        return True
    alnum = sum(1 for ch in t if ch.isascii() and ch.isalnum())
    return len(words) == 0 and len(t) >= 6 and (weird + alnum) >= len(t) * 0.6 and weird >= 2


def strip_garbled_prefix(text):
    """剥离行首的乱码符号串（如 `!"#$%&'()* 基本信息` → `基本信息`）。"""
    m = C.RE_GARBLED_PREFIX.match(text)
    if not m:
        return text, False
    rest = text[m.end():].strip()
    return (rest, True) if rest else (text, False)


def ends_sentence(text):
    t = text.rstrip()
    if not t:
        return False
    if t[-1] == ".":
        # 人名首字母/缩写（如 "K."）与序号 "1." 不算句末
        if re.search(r"(?:^|[\s(（])[A-Za-z0-9]\.$", t):
            return False
        return True
    return t[-1] in C.SENTENCE_END


def extract_lines(page, margin_x0):
    """返回 [{text, size, x0, font, indent}]，已过滤页眉页脚带、页码与坏字体残骸。"""
    out = []
    page_h = page.rect.height
    header_band = min(C.HEADER_BAND, page_h * 0.08)
    footer_band = min(C.FOOTER_BAND, page_h * 0.08)
    d = page.get_text("dict")
    for block in d.get("blocks", []):
        if block.get("type") != 0:
            continue
        for line in block.get("lines", []):
            spans = line.get("spans", [])
            text = "".join(s.get("text", "") for s in spans).strip()
            if not text:
                continue
            y0, y1 = line["bbox"][1], line["bbox"][3]
            if y1 <= header_band or y0 >= page_h - footer_band:
                continue  # 页眉/页脚/页码
            if C.RE_PURE_NUM.match(text):
                continue
            if len(text) <= 3 and not RE_CJK.search(text) and not any(ch.isalnum() for ch in text):
                continue  # 纯标点碎片（. - 之类）
            if C.RE_GARBAGE.match(text) and not C.RE_SYMBOL_ONLY.match(text):
                continue
            size = round(max((s.get("size", 0) for s in spans), default=0), 1)
            main_span = max(spans, key=lambda s: len(s.get("text", "")))
            out.append({
                "text": text,
                "size": size,
                "x0": line["bbox"][0],
                "font": main_span.get("font", ""),
                "indent": line["bbox"][0] > margin_x0 + 8,
            })
    return out


def join_cjk(a, b):
    """拼接两行文本：两侧都是 ASCII 字母数字时补空格，否则直接连接。"""
    if a and b and a[-1].isascii() and a[-1].isalnum() and b[0].isascii() and b[0].isalnum():
        return a + " " + b
    return a + b


def extract_images(page, vol_no, seen_hash):
    """提取当前页的内嵌图片，返回文件名列表（按内容哈希去重）。"""
    names = []
    doc = page.parent
    for img in page.get_images(full=True):
        xref = img[0]
        try:
            pix = fitz.Pixmap(doc, xref)
        except Exception:
            continue
        if pix.width < C.MIN_IMG_SIZE or pix.height < C.MIN_IMG_SIZE:
            pix = None
            continue
        if pix.n - pix.alpha > 3:  # CMYK 等 → RGB
            pix = fitz.Pixmap(fitz.csRGB, pix)
        try:
            raw = pix.tobytes("png")
        except Exception:
            pix = None
            continue
        h = hashlib.md5(raw).hexdigest()
        if h in seen_hash:
            names.append(seen_hash[h])
        else:
            name = f"img_v{vol_no}_x{xref}.png"
            with open(os.path.join(C.ASSETS_POOL, name), "wb") as f:
                f.write(raw)
            seen_hash[h] = name
            names.append(name)
        pix = None
    return names


def main():
    import shutil
    if os.path.isdir(C.ATOMIC_DIR):
        shutil.rmtree(C.ATOMIC_DIR)  # 原子笔记是可重建产物，重跑前清空
    os.makedirs(C.ATOMIC_DIR, exist_ok=True)
    os.makedirs(C.ASSETS_POOL, exist_ok=True)
    seen_hash = {}
    if os.path.isdir(C.ASSETS_POOL):
        for n in os.listdir(C.ASSETS_POOL):
            with open(os.path.join(C.ASSETS_POOL, n), "rb") as f:
                seen_hash[hashlib.md5(f.read()).hexdigest()] = n

    pdfs = sorted(f for f in os.listdir(C.PDF_DIR) if f.lower().endswith(".pdf"))
    report_rows = []
    warnings = []
    garbled_log = []          # (册, 页, 字体, 原文前60字)
    stats = Counter()         # line_merge / para_new / bullet_merge / number_merge / garbled_drop / garbled_prefix

    for pdf_name in pdfs:
        m = C.RE_VOLUME.match(pdf_name)
        if not m:
            warnings.append(f"文件名无编号前缀，跳过：{pdf_name}")
            continue
        vol = m.group(1)
        year_label = C.YEAR_LABEL.get(vol, f"第{vol}册")
        base_year = C.YEAR_BASE.get(vol, 2015)
        doc = fitz.open(os.path.join(C.PDF_DIR, pdf_name))

        # 正文基准字号与左边距：全文档直方图（按字符数加权）取众数
        size_counter = Counter()
        x0_counter = Counter()
        page_texts = []
        for pno in range(doc.page_count):
            page = doc[pno]
            page_texts.append(page.get_text("text"))
            for block in page.get_text("dict").get("blocks", []):
                if block.get("type") != 0:
                    continue
                for line in block.get("lines", []):
                    spans = line.get("spans", [])
                    t = "".join(sp.get("text", "") for sp in spans).strip()
                    if t:
                        size_counter[round(max(sp.get("size", 0) for sp in spans), 1)] += len(t)
                        x0_counter[round(line["bbox"][0])] += len(t)
        body_size = size_counter.most_common(1)[0][0] if size_counter else 10.0
        margin_x0 = x0_counter.most_common(1)[0][0] if x0_counter else 0.0
        toc_pages = {pno for pno in range(doc.page_count) if is_toc_page(page_texts[pno])}

        # 条目流：每个条目带 owner（所属笔记序号，从 1 开始）
        items = []          # {kind: h/t/l/img, text, page, owner}
        notes = []          # {seq, kind, no, title, part, first_page}
        part = None
        owner = 0
        seq = 0
        pending_bullet = False
        pending_number = None

        for pno in range(doc.page_count):
            if pno == 0 or pno in toc_pages:
                continue
            page = doc[pno]
            img_names = extract_images(page, vol, seen_hash)

            def append_item(kind, text):
                if owner > 0:
                    items.append({"kind": kind, "text": text, "page": pno, "owner": owner})

            for ln in extract_lines(page, margin_x0):
                text = ln["text"]
                size = ln["size"]

                # 1) 乱码前缀剥离：如 `!"#$%&'()* 基本信息`
                text, stripped = strip_garbled_prefix(text)
                if stripped:
                    stats["garbled_prefix"] += 1

                # 2) 整行乱码：丢弃并记录，不生成标题/正文
                if is_garbled(text):
                    garbled_log.append((vol, pno + 1, ln["font"], text[:60]))
                    stats["garbled_drop"] += 1
                    continue

                # 3) 纯项目符号行：挂起，让下一行成为列表项
                if C.RE_SYMBOL_ONLY.match(text):
                    pending_bullet = True
                    continue

                # 4) 行首符号 + 正文（如 `❖ 便宜货的思想`）
                bullet_here = False
                mbul = C.RE_BULLET_PREFIX.match(text)
                if mbul and mbul.end() < len(text):
                    rest = text[mbul.end():].strip()
                    if rest and RE_CJK.search(rest):
                        text = rest
                        bullet_here = True

                # 5) 笔记边界（部分/书目/NOTE/书名/基本信息）
                mp = C.RE_PART.match(text)
                if mp and size >= body_size + 1.0:
                    part = mp.group(1).strip()
                    pending_bullet = False
                    pending_number = None
                    continue
                mb = C.RE_BOOK.match(text)
                mn = C.RE_NOTE.match(text)
                mtl = C.RE_TITLE_LINE.match(text)
                mba = C.RE_INFO_ANCHOR.match(text)
                if mb or mn or mtl or mba:
                    pending_bullet = False
                    pending_number = None
                    seq += 1
                    owner = seq
                    if mb:
                        title = C.RE_TRAIL_DOTS.sub("", C.RE_TRAIL_DATE.sub("", mb.group(2))).strip()
                        notes.append(dict(seq=seq, kind="book", no=mb.group(1),
                                          title=title, part=part, first_page=pno + 1))
                    elif mn:
                        no = mn.group(1) or str(seq)
                        title = C.RE_TRAIL_DOTS.sub("", mn.group(2)).strip()
                        if not re.search(r"[\u4e00-\u9fff]", title):
                            md_ = C.RE_DATE_IN_TITLE.search(title)
                            title = f"NOTE {md_.group(1)}-{int(md_.group(2)):02d}-{int(md_.group(3)):02d}（主题缺失）" if md_ \
                                else "NOTE（主题缺失）"
                        notes.append(dict(seq=seq, kind="note", no=no,
                                          title=title, part=part, first_page=pno + 1))
                    elif mtl:
                        title = mtl.group(1).strip().strip("《》").strip()
                        notes.append(dict(seq=seq, kind="book", no="",
                                          title=title or "读书笔记", part=part, first_page=pno + 1,
                                          derive=True))
                    else:  # 08 册：以“基本信息”块为边界，标题后置派生
                        notes.append(dict(seq=seq, kind="book", no="",
                                          title="", part=part, first_page=pno + 1,
                                          derive=True))
                    continue
                if owner == 0:
                    continue  # 第一个书目/NOTE 之前的扉页文字丢弃

                # 6) 孤立编号行：挂起编号，让下一行成为有序列表项
                if C.RE_ORPHAN_NUMBER.match(text):
                    pending_number = text.rstrip(".)、")
                    pending_bullet = False
                    continue

                # 7) 行首双编号（2. 3. 历史的作用）只留后一个
                mdbl = C.RE_DOUBLE_NUMBER.match(text)
                if mdbl:
                    text = text[mdbl.start(2):]

                # 8) 标题：章节正则或字号显著大于正文（列表项不按标题处理）
                is_heading = (
                    (C.RE_CHAPTER.match(text) and len(text) < 60)
                    or (size >= body_size + 1.0 and len(text) < 60)
                )
                is_list_item = pending_bullet or bullet_here or pending_number is not None
                is_ordered_line = (not is_list_item) and bool(C.RE_ORDERED_LINE.match(text))

                if is_list_item:
                    if pending_number is not None:
                        text = f"{pending_number}. {text}"
                        stats["number_merge"] += 1
                    else:
                        text = f"- {text}"
                        stats["bullet_merge"] += 1
                    pending_bullet = False
                    pending_number = None
                    append_item("l", text)
                elif is_heading:
                    pending_bullet = False
                    pending_number = None
                    append_item("h", text)
                elif is_ordered_line:
                    pending_bullet = False
                    pending_number = None
                    append_item("l", text)
                else:
                    append_item("t", text)
            if img_names and owner > 0:
                for n in img_names:
                    items.append({"kind": "img", "text": n, "page": pno, "owner": owner})

        # 写出原子 md：按句末标点合并续行、孤立符号/编号并入列表项
        bodies = {n["seq"]: [] for n in notes}
        pending = {}  # owner -> {"text": str, "is_list": bool}

        def flush(ow):
            cur = pending.pop(ow, None)
            if cur is not None:
                bodies[ow].append(cur["text"])

        for it in items:
            ow = it["owner"]
            if ow not in bodies:
                continue
            kind, payload = it["kind"], it["text"]
            if kind == "t":
                cur = pending.get(ow)
                if cur is None:
                    pending[ow] = {"text": payload, "is_list": False}
                elif C.RE_FIELD_LINE.match(payload):
                    flush(ow)
                    stats["field_new"] += 1
                    pending[ow] = {"text": payload, "is_list": False}
                elif ends_sentence(cur["text"]):
                    bodies[ow].append(cur["text"])
                    stats["para_new"] += 1
                    pending[ow] = {"text": payload, "is_list": False}
                else:
                    cur["text"] = join_cjk(cur["text"], payload)
                    stats["line_merge"] += 1
            elif kind == "l":
                flush(ow)
                pending[ow] = {"text": payload, "is_list": True}
            elif kind == "h":
                flush(ow)
                bodies[ow].append(f"## {payload}")
            elif kind == "img":
                flush(ow)
                bodies[ow].append(f"![图](../../../assets_pool/{payload})")
        for ow in list(pending):
            flush(ow)

        for n in notes:
            if n.get("derive"):
                lines = bodies[n["seq"]]
                body_head = "\n".join(lines[:12])
                title = n["title"]
                author_m = re.search(r"作者\s*[:：]\s*(.+)", body_head)
                if not title:
                    if author_m:
                        title = f"读书笔记（{author_m.group(1).strip()[:24]}）"
                    else:
                        title = f"读书笔记（第{n['seq']}篇）"
                n["title"] = title
            init_cat = C.PART_MAP.get(n["part"], C.CAT_PENDING)
            folder = f"{year_label}/{init_cat}"
            note_id = f"note_v{vol}_{n['seq']:03d}"
            created = (date(base_year, 1, 1) + timedelta(days=n["seq"] - 1)).isoformat() + "T09:00:00Z"
            body = "\n\n".join(bodies[n["seq"]])
            fm = [
                f'id: "{note_id}"',
                'type: "reading_note"' if n["kind"] == "book" else 'type: "note"',
                f'project: "{C.RESEARCH_ID}"',
                f'folder: "{folder}"',
                f'title: "{n["title"]}"',
                f'book: "{n["title"] if n["kind"] == "book" else ""}"',
                'author: ""',
                'page: ""',
                f'source: "书海求珠 第{vol}册（{year_label}）"',
                f'created: "{created}"',
                'tags: "[]"',
                f'part: "{n["part"] or ""}"',
            ]
            content = "---\n" + "\n".join(fm) + "\n---\n\n## 正文\n\n" + body + "\n"
            fname = f"{n['seq']:03d}-{safe_filename(n['title'])}.md"
            out_dir = os.path.join(C.ATOMIC_DIR, year_label, init_cat)
            os.makedirs(out_dir, exist_ok=True)
            with open(os.path.join(out_dir, fname), "w", encoding="utf-8") as f:
                f.write(content)

        report_rows.append((vol, pdf_name, doc.page_count, len(toc_pages), len(notes), sum(len("\n\n".join(bodies[n["seq"]])) for n in notes)))
        print(f"[{vol}] {pdf_name}: {doc.page_count}页, 跳过目录{len(toc_pages)}页, "
              f"切出 {len(notes)} 条笔记, 正文 {report_rows[-1][-1]} 字符")
        doc.close()

    lines = ["# PDF 提取与原子化报告\n",
             "| 册 | 文件 | 总页数 | 跳过目录页 | 笔记数 | 正文字符 |",
             "|---|---|---|---|---|---|"]
    for vol, name, pages, toc, n, chars in report_rows:
        lines.append(f"| {vol} | {name} | {pages} | {toc} | {n} | {chars} |")
    total_notes = sum(r[4] for r in report_rows)
    lines.append(f"\n合计 **{total_notes}** 条原子笔记；图片池 {len(seen_hash)} 张。")
    lines.append("\n## 段落重建统计\n")
    lines.append(f"- 续行合并（未以句末标点结束的上一行）：{stats['line_merge']} 次")
    lines.append(f"- 新段（句末标点处断开）：{stats['para_new']} 次")
    lines.append(f"- 项目符号并入列表项：{stats['bullet_merge']} 次")
    lines.append(f"- 孤立编号并入列表项：{stats['number_merge']} 次")
    lines.append(f"- 乱码行剥离前缀：{stats['garbled_prefix']} 次；整行丢弃：{stats['garbled_drop']} 行")
    if warnings:
        lines.append("\n## 警告\n")
        lines.extend(f"- {w}" for w in warnings)
    with open(os.path.join(C.REPORT_DIR, "提取报告.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

    glines = ["# 乱码标题 / 乱码行清单\n",
              "坏字体映射（缺 ToUnicode）产生的行，未 OCR 无法还原；已从资料中剔除，供对照原书手工补标题。\n",
              "| 册 | 页 | 字体 | 原文（前 60 字） |", "|---|---|---|---|"]
    for vol, pno, font, text in garbled_log:
        glines.append(f"| {vol} | {pno} | {font} | {text.replace('|', '｜')} |")
    with open(os.path.join(C.REPORT_DIR, "乱码标题清单.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(glines) + "\n")

    print(f"合计 {total_notes} 条原子笔记，图片 {len(seen_hash)} 张。报告：外脑构建/提取报告.md")
    print(f"段落统计：{dict(stats)}")


if __name__ == "__main__":
    main()
