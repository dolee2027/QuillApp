# -*- coding: utf-8 -*-
"""step3：原子 md → v2 资料包「我的外脑.qwproj」。

包结构（与 App 的 v2 资料库一致）：
  我的外脑.qwproj/
  ├── work.json                 { id, name, schemaVersion:2, createdAt }
  └── 资料/我的外脑/
      ├── research.json         { id, name, schemaVersion:2, createdAt }
      ├── outline.json          folder 树：年度 → 分类 → 笔记（按 created 排序）
      ├── sections/<id>.qwdoc.json  { schemaVersion:2, title, doc:{paragraphs} }
      └── assets/<img>.png      图片随包复制，文档只存文件名（移动包不失效）
"""

import json
import os
import re
import shutil
import struct
import sys
from datetime import datetime, timezone

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C

NOW_ISO = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
RE_IMG_LINE = re.compile(r"^!\[.*?\]\((.+?)\)\s*$")
RE_MD_BOLD_ITAL = re.compile(r"\*\*(.+?)\*\*|\*(.+?)\*")
RE_LIST_BULLET = re.compile(r"^[-*•]\s+")
RE_LIST_ORDERED = re.compile(r"^\d+[.、)]\s*")
PUA_RE = re.compile(r"[\uF000-\uF0FF]")
# 行首的项目符号/缺字占位（与 Quill 内容整理保持一致的清理口径）
LEAD_SYMBOL_RE = re.compile(r"^[" + re.escape("⁃❖•§¡¿●○■□▯▪◦·") + r"]+\s*")
RE_DOUBLE_NUMBER = re.compile(r"^(\d{1,2})[.)、]\s*(\d{1,2})[.)、]\s*(?=[\u4e00-\u9fffA-Za-z])")


def clean_import_line(line, preserve_leading=False):
    """防御性清理：PUA 缺字符号、缺字方框、行首项目符号、行首双编号。

    preserve_leading=True 时保留行首全角空格（Word 版编号的层级缩进）。
    """
    prefix = ""
    if preserve_leading:
        m_lead = re.match(r"^[\u3000]+", line)
        if m_lead:
            prefix = m_lead.group(0)
            line = line[len(prefix):]
    line = PUA_RE.sub(" ", line)
    line = line.replace("\uFFFD", " ").replace("□", " ").replace("▯", " ")
    line = line.strip()
    if not line:
        return ""
    m = RE_DOUBLE_NUMBER.match(line)
    if m:
        line = line[m.start(2):]
    line = LEAD_SYMBOL_RE.sub("", line).strip()
    line = re.sub(r" {2,}", " ", line)
    return prefix + line


def parse_frontmatter(text):
    if not text.startswith("---"):
        return {}, text
    end = text.find("\n---", 3)
    if end < 0:
        return {}, text
    fields = {}
    for line in text[4:end].splitlines():
        if ":" in line:
            k, _, v = line.partition(":")
            fields[k.strip()] = v.strip().strip('"')
    return fields, text[end + 4:].lstrip("\n")


def parse_runs(text):
    """把 **粗体** / *斜体* 拆成 TextRun。"""
    runs = []
    pos = 0
    for m in RE_MD_BOLD_ITAL.finditer(text):
        if m.start() > pos:
            runs.append({"text": text[pos:m.start()]})
        bold = m.group(1) is not None
        seg = m.group(1) if bold else m.group(2)
        attrs = {"bold": True} if bold else {"italic": True}
        runs.append({"text": seg, "attrs": attrs})
        pos = m.end()
    if pos < len(text):
        runs.append({"text": text[pos:]})
    return runs or [{"text": text}]


def image_dimensions(path):
    """读 PNG/JPEG 像素尺寸；优先用 PyMuPDF，不可用时纯 Python 解析。"""
    try:
        import fitz
        pix = fitz.Pixmap(path)
        try:
            return pix.width, pix.height
        finally:
            pix = None
    except Exception:
        pass
    with open(path, "rb") as f:
        data = f.read(64 * 1024)
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        w, h = struct.unpack(">II", data[16:24])
        return w, h
    if data[:2] == b"\xff\xd8":  # JPEG：扫描 SOF 段
        i = 2
        while i + 9 < len(data):
            if data[i] != 0xFF:
                i += 1
                continue
            marker = data[i + 1]
            if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7,
                          0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                h, w = struct.unpack(">HH", data[i + 5:i + 9])
                return w, h
            seg_len = struct.unpack(">H", data[i + 2:i + 4])[0]
            i += 2 + seg_len
    raise ValueError(f"无法读取图片尺寸：{path}")


def md_to_paragraphs(body, note_id, preserve_numbering=False):
    """原子 md 正文 → RichDoc 段落数组。

    preserve_numbering=True 时：有序编号保留为正文文本（含前导全角空格层级缩进），
    不转成自动编号的 ordered 样式（避免跨层级编号被重排／丢失）。
    """
    paragraphs = []
    para_idx = 0
    ordered_idx = 0
    prev_was_ordered = False

    def add(style, runs=None, image=None):
        nonlocal para_idx
        p = {"id": f"p_{note_id}_{para_idx:03d}", "style": style}
        p["runs"] = runs if runs is not None else [{"text": ""}]
        if image:
            p["image"] = image
        paragraphs.append(p)
        para_idx += 1

    for raw in body.splitlines():
        line = clean_import_line(raw.rstrip(), preserve_leading=preserve_numbering)
        if not line:
            continue
        if line == "## 正文":
            continue  # 原子 md 的节标记，不是正文内容
        m = RE_IMG_LINE.match(line.strip())
        if m:
            filename = os.path.basename(m.group(1))
            add("body", image={"filename": filename})
            continue
        if line.startswith("#### "):
            add("h3", parse_runs(line[5:].strip()))
            continue
        if line.startswith("### "):
            add("h2", parse_runs(line[4:].strip()))
            continue
        if line.startswith("## "):
            add("h1", parse_runs(line[3:].strip()))
            continue
        if line.startswith("> "):
            add("quote", parse_runs(line[2:].strip()))
            continue
        if RE_LIST_BULLET.match(line):
            add("bullet", parse_runs(RE_LIST_BULLET.sub("", line, count=1)))
            continue
        if RE_LIST_ORDERED.match(line) and not preserve_numbering:
            ordered_idx = ordered_idx + 1 if prev_was_ordered else 1
            prev_was_ordered = True
            add("ordered", parse_runs(RE_LIST_ORDERED.sub("", line, count=1)))
            continue
        prev_was_ordered = False
        add("body", parse_runs(line))

    if not paragraphs:
        add("body", [{"text": ""}])
    return paragraphs


def folder_node(node_id, title, children):
    return {"id": node_id, "title": title, "kind": "folder",
            "synopsis": "", "status": "draft", "children": children}


def main():
    # 读取全部原子笔记
    notes = []
    for root, _dirs, files in os.walk(C.ATOMIC_DIR):
        for fn in files:
            if not fn.endswith(".md"):
                continue
            path = os.path.join(root, fn)
            with open(path, encoding="utf-8") as f:
                text = f.read()
            fm, body = parse_frontmatter(text)
            if not fm.get("id"):
                print(f"!! 跳过（无 id）：{path}")
                continue
            folder = fm.get("folder", "")
            parts = folder.split("/")
            notes.append(dict(id=fm["id"], title=fm.get("title") or fn[:-3],
                              year=parts[0] if parts else "",
                              cat=parts[1] if len(parts) > 1 else C.CAT_PENDING,
                              created=fm.get("created", "1970-01-01T00:00:00Z"),
                              numbering=fm.get("numbering", ""),
                              body=body, used_images=[]))
    if not notes:
        print("没有原子笔记，请先运行 step1/step2。")
        return

    # 清理并重建包目录
    if os.path.isdir(C.PACKAGE_DIR):
        shutil.rmtree(C.PACKAGE_DIR)
    research_dir = os.path.join(C.PACKAGE_DIR, "资料", C.WORK_NAME)
    sections_dir = os.path.join(research_dir, "sections")
    assets_dir = os.path.join(research_dir, "assets")
    os.makedirs(sections_dir)
    os.makedirs(assets_dir)

    used_images = set()

    # sections/*.qwdoc.json + 收集图片引用
    for n in sorted(notes, key=lambda x: x["id"]):
        paragraphs = md_to_paragraphs(n["body"], n["id"],
                                      preserve_numbering=(n.get("numbering") == "preserve"))
        # 把图片文件名补全为引用并记录
        for p in paragraphs:
            if "image" in p:
                fn = p["image"]["filename"]
                src = os.path.join(C.ASSETS_POOL, fn)
                if not os.path.exists(src):
                    print(f"!! 图片缺失：{fn}（笔记 {n['id']}）")
                    p["image"]["filename"] = ""
                    continue
                used_images.add(fn)
                w, h = image_dimensions(src)
                p["image"].update({
                    "id": f"img_{n['id']}_{p['id'][-3:]}",
                    "scale": 1.0,
                    "naturalWidth": round(w / 2.0, 1),
                    "naturalHeight": round(h / 2.0, 1),
                    "pixelWidth": w,
                    "pixelHeight": h,
                })
        doc = {"schemaVersion": 2, "paragraphs": paragraphs}
        payload = {"schemaVersion": 2, "title": n["title"], "doc": doc}
        with open(os.path.join(sections_dir, f"{n['id']}.qwdoc.json"), "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False, indent=2, sort_keys=True)

    # outline.json：年度 → 分类 → 笔记（按 created 排序）
    def year_base(label):
        bases = [y for y, lab in C.YEAR_LABEL.items() if lab == label]
        return min((C.YEAR_BASE[b] for b in bases), default=9999)

    roots = []
    for year in sorted({n["year"] for n in notes}, key=year_base):
        cats = []
        for cat in C.CATEGORIES + [C.CAT_PENDING]:
            group = [n for n in notes if n["year"] == year and n["cat"] == cat]
            if not group:
                continue
            leaves = []
            for n in sorted(group, key=lambda x: x["created"]):
                leaf = {"id": n["id"], "title": n["title"], "kind": "section",
                        "synopsis": "", "status": "draft", "createdAt": n["created"], "children": []}
                leaves.append(leaf)
            cats.append(folder_node(f"folder_{year}_{cat}", cat, leaves))
        roots.append(folder_node(f"folder_{year}", year, cats))
    with open(os.path.join(research_dir, "outline.json"), "w", encoding="utf-8") as f:
        json.dump(roots, f, ensure_ascii=False, indent=2, sort_keys=True)

    # work.json / research.json
    with open(os.path.join(C.PACKAGE_DIR, "work.json"), "w", encoding="utf-8") as f:
        json.dump({"id": C.WORK_ID, "name": C.WORK_NAME, "schemaVersion": 2, "createdAt": NOW_ISO},
                  f, ensure_ascii=False, indent=2, sort_keys=True)
    with open(os.path.join(research_dir, "research.json"), "w", encoding="utf-8") as f:
        json.dump({"id": C.RESEARCH_ID, "name": C.WORK_NAME, "schemaVersion": 2, "createdAt": NOW_ISO},
                  f, ensure_ascii=False, indent=2, sort_keys=True)

    # 复制被引用图片进包
    for fn in sorted(used_images):
        shutil.copy2(os.path.join(C.ASSETS_POOL, fn), os.path.join(assets_dir, fn))

    # 自检：所有 JSON 可解析、图片齐全
    ok = True
    for root, _dirs, files in os.walk(C.PACKAGE_DIR):
        for fn in files:
            if fn.endswith(".json"):
                try:
                    with open(os.path.join(root, fn), encoding="utf-8") as f:
                        json.load(f)
                except Exception as e:
                    ok = False
                    print(f"!! JSON 损坏：{os.path.join(root, fn)}: {e}")
    for n in notes:
        for p in json.load(open(os.path.join(sections_dir, f"{n['id']}.qwdoc.json"), encoding="utf-8"))["doc"]["paragraphs"]:
            if "image" in p and p["image"].get("filename"):
                if not os.path.exists(os.path.join(assets_dir, p["image"]["filename"])):
                    ok = False
                    print(f"!! 包内缺图：{p['image']['filename']}")

    print(f"包已生成：{C.PACKAGE_DIR}")
    print(f"笔记 {len(notes)} 条，图片 {len(used_images)} 张，自检{'通过' if ok else '未通过'}")


if __name__ == "__main__":
    main()
