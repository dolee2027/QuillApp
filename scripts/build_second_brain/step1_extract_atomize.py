# -*- coding: utf-8 -*-
"""step1：PDF → 原子 md（唯一中间产物）+ assets_pool 图片。

- 逐页提取文本（PyMuPDF），用字号启发式还原标题层级；
- 跳过封面与目录页；
- 按「书目N：」/「NOTE N：」边界切分成原子笔记；
- 提取内嵌图片到 assets_pool（按内容哈希去重、过滤小图）；
- 输出 提取报告.md。
"""

import hashlib
import os
import re
import sys
from collections import Counter
from datetime import date, timedelta

import fitz  # PyMuPDF

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C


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


def page_lines(page, margin_x0):
    """返回 [(text, size, new_para), ...]，过滤页眉页脚与纯页码行。

    new_para：该行是否为段落起始（首行缩进或列表编号缩进超过左边距 8pt）。
    """
    out = []
    d = page.get_text("dict")
    for block in d.get("blocks", []):
        if block.get("type") != 0:
            continue
        block_lines = []
        for line in block.get("lines", []):
            spans = line.get("spans", [])
            text = "".join(s.get("text", "") for s in spans).strip()
            if not text:
                continue
            size = max((s.get("size", 0) for s in spans), default=0)
            block_lines.append((text, round(size, 1), line["bbox"][0]))
        if not block_lines:
            continue
        # 页眉页脚：块内首/末行是纯数字或孤立的“读书笔记”
        if len(block_lines) <= 2:
            for idx in (0, len(block_lines) - 1):
                if block_lines[idx] is None:
                    continue
                t = block_lines[idx][0]
                if C.RE_PURE_NUM.match(t) or t in ("读书笔记", "目 录", "目录"):
                    block_lines[idx] = None
        for text, size, x0 in (x for x in block_lines if x):
            out.append((text, size, x0 > margin_x0 + 8))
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
        items = []          # (kind, payload, page, owner)
        notes = []          # {seq, kind, no, title, part, first_page}
        part = None
        owner = 0
        seq = 0

        for pno in range(doc.page_count):
            if pno == 0 or pno in toc_pages:
                continue
            page = doc[pno]
            img_names = extract_images(page, vol, seen_hash)
            for text, size, new_para in page_lines(page, margin_x0):
                if C.RE_GARBAGE.match(text):
                    continue  # 坏字体标题残骸（纯符号行）
                mp = C.RE_PART.match(text)
                if mp and size >= body_size + 1.0:
                    part = mp.group(1).strip()
                    continue
                mb = C.RE_BOOK.match(text)
                mn = C.RE_NOTE.match(text)
                mtl = C.RE_TITLE_LINE.match(text)
                mba = C.RE_INFO_ANCHOR.match(text)
                if mb or mn or mtl or mba:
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
                            # 坏字体 NOTE：主题乱码，仅日期可辨 → 从乱码中提取日期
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
                if C.RE_CHAPTER.match(text) and len(text) < 60:
                    items.append(("h", text, pno, owner, None))
                elif size >= body_size + 1.0 and len(text) < 60:
                    items.append(("h", text, pno, owner, None))
                else:
                    items.append(("t", text, pno, owner, new_para))
            if img_names and owner > 0:
                for n in img_names:
                    items.append(("img", n, pno, owner, None))

        # 写出原子 md
        vol_chars = 0
        bodies = {n["seq"]: [] for n in notes}
        pending = {}  # owner -> 当前段落文本
        for kind, payload, pno, ow, np_ in items:
            if ow not in bodies:
                continue
            if kind == "t":
                if ow in pending and np_:
                    bodies[ow].append(pending.pop(ow))  # 新段落起始 → 结束上一段
                if ow in pending:
                    pending[ow] = join_cjk(pending[ow], payload)
                else:
                    pending[ow] = payload
            else:
                if ow in pending:
                    bodies[ow].append(pending.pop(ow))
                if kind == "h":
                    bodies[ow].append(f"## {payload}")
                elif kind == "img":
                    bodies[ow].append(f"![图](../../../assets_pool/{payload})")
        for ow, text in pending.items():
            if ow in bodies:
                bodies[ow].append(text)

        for n in notes:
            # 坏字体册：从正文前部的“书名：/作者：/阅读日期”行派生标题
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
            vol_chars += len(body)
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

        report_rows.append((vol, pdf_name, doc.page_count, len(toc_pages), len(notes), vol_chars))
        print(f"[{vol}] {pdf_name}: {doc.page_count}页, 跳过目录{len(toc_pages)}页, "
              f"切出 {len(notes)} 条笔记, 正文 {vol_chars} 字符")
        doc.close()

    lines = ["# PDF 提取与原子化报告\n",
             "| 册 | 文件 | 总页数 | 跳过目录页 | 笔记数 | 正文字符 |",
             "|---|---|---|---|---|---|"]
    for vol, name, pages, toc, n, chars in report_rows:
        lines.append(f"| {vol} | {name} | {pages} | {toc} | {n} | {chars} |")
    total_notes = sum(r[4] for r in report_rows)
    lines.append(f"\n合计 **{total_notes}** 条原子笔记；图片池 {len(seen_hash)} 张。")
    if warnings:
        lines.append("\n## 警告\n")
        lines.extend(f"- {w}" for w in warnings)
    with open(os.path.join(C.REPORT_DIR, "提取报告.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    print(f"合计 {total_notes} 条原子笔记，图片 {len(seen_hash)} 张。报告：外脑构建/提取报告.md")


if __name__ == "__main__":
    main()
