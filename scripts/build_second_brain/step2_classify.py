# -*- coding: utf-8 -*-
"""step2：原子 md 归类（三层规则）→ 移动文件 + 更新 folder + 分类报告.md。

规则优先级：分类覆盖.json > 书目→读书笔记 > 好言好语→收录
           > 标题关键词（感悟词→心得笔记；技术词→日常学习）> 部分映射 > 待定
"""

import json
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import config as C


def parse_frontmatter(text):
    if not text.startswith("---"):
        return {}, text
    end = text.find("\n---", 3)
    if end < 0:
        return {}, text
    fm_block = text[4:end]
    body = text[end + 4:].lstrip("\n")
    fields = {}
    for line in fm_block.splitlines():
        if ":" in line:
            k, _, v = line.partition(":")
            fields[k.strip()] = v.strip().strip('"')
    return fields, body


def set_field(fm_block_lines, key, value):
    out = []
    found = False
    for line in fm_block_lines:
        if line.split(":")[0].strip() == key:
            out.append(f'{key}: "{value}"')
            found = True
        else:
            out.append(line)
    if not found:
        out.append(f'{key}: "{value}"')
    return out


def classify(title, kind, part, override):
    if override:
        return override, "覆盖文件"
    if part == "好言好语":
        return C.CAT_COLLECT, "部分：好言好语→收录"
    if kind in ("book", "reading_note"):
        return C.CAT_READING, "书目→读书笔记"
    for kw in C.THOUGHT_KEYWORDS:
        if kw in title:
            return C.CAT_THOUGHT, f"感悟词「{kw}」"
    for kw in C.TECH_KEYWORDS:
        if kw in title:
            return C.CAT_STUDY, f"技术词「{kw}」"
    if kind == "note" and (not part or part not in C.PART_MAP):
        return C.CAT_THOUGHT, "NOTE 默认归心得笔记"
    if part and part in C.PART_MAP:
        return C.PART_MAP[part], f"部分「{part}」映射"
    return C.CAT_PENDING, "未命中规则"


def main():
    override_path = os.path.join(C.REPORT_DIR, "分类覆盖.json")
    overrides = {}
    if os.path.exists(override_path):
        with open(override_path, encoding="utf-8") as f:
            overrides = json.load(f)

    rows = []  # (id, title, year, old_cat, new_cat, rule, path, kind, part, fm_block, body)
    for root, _dirs, files in os.walk(C.ATOMIC_DIR):
        rel = os.path.relpath(root, C.ATOMIC_DIR)
        if rel == ".":
            continue
        parts = rel.split(os.sep)
        year = parts[0]
        old_cat = parts[1] if len(parts) > 1 else C.CAT_PENDING
        for fn in files:
            if not fn.endswith(".md"):
                continue
            path = os.path.join(root, fn)
            with open(path, encoding="utf-8") as f:
                text = f.read()
            fm, body = parse_frontmatter(text)
            note_id = fm.get("id", "")
            title = fm.get("title", "") or fn[:-3]
            kind = fm.get("type", "")
            part = fm.get("part", "")
            new_cat, rule = classify(title, kind, part, overrides.get(note_id))
            rows.append(dict(id=note_id, title=title, year=year, old_cat=old_cat,
                             cat=new_cat, rule=rule, path=path, body=body,
                             fm_lines=text.split("\n---\n")[0].splitlines()[1:] if text.startswith("---") else []))

    moved = 0
    for r in rows:
        if r["cat"] == r["old_cat"]:
            continue
        new_dir = os.path.join(C.ATOMIC_DIR, r["year"], r["cat"])
        os.makedirs(new_dir, exist_ok=True)
        new_path = os.path.join(new_dir, os.path.basename(r["path"]))
        shutil.move(r["path"], new_path)
        r["path"] = new_path
        moved += 1

    # 清理空目录（失败不影响结果）
    for root, dirs, files in os.walk(C.ATOMIC_DIR, topdown=False):
        if not dirs and not files and root != C.ATOMIC_DIR:
            try:
                os.rmdir(root)
            except OSError:
                pass

    # folder 字段与文件同步
    for r in rows:
        folder = f"{r['year']}/{r['cat']}"
        fm_lines = r["fm_lines"]
        old_folder = ""
        for line in fm_lines:
            if line.split(":")[0].strip() == "folder":
                old_folder = line.partition(":")[2].strip().strip('"')
        if old_folder != folder:
            fm_lines = set_field(fm_lines, "folder", folder)
            with open(r["path"], "w", encoding="utf-8") as f:
                f.write("---\n" + "\n".join(fm_lines) + "\n---\n\n" + r["body"])

    # 分类报告
    lines = ["# 分类报告\n",
             f"共 {len(rows)} 条笔记；本次移动 {moved} 个文件。优先级：覆盖文件 > 书目 > 收录 > 关键词 > 部分映射 > 待定。\n"]
    for cat in C.CATEGORIES + [C.CAT_PENDING]:
        group = [r for r in rows if r["cat"] == cat]
        if not group:
            continue
        lines.append(f"\n## {cat}（{len(group)} 条）\n")
        lines.append("| id | 标题 | 年度 | 规则 |")
        lines.append("|---|---|---|---|")
        for r in sorted(group, key=lambda x: x["id"]):
            lines.append(f"| {r['id']} | {r['title']} | {r['year']} | {r['rule']} |")
    pend = [r for r in rows if r["cat"] == C.CAT_PENDING]
    if pend:
        lines.append('\n> 上面「待定」的笔记请裁决：把 "id": "分类" 写入 分类覆盖.json 后重跑本脚本。')
    with open(os.path.join(C.REPORT_DIR, "分类报告.md"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")

    counts = {c: sum(1 for r in rows if r["cat"] == c) for c in C.CATEGORIES + [C.CAT_PENDING]}
    print("分类完成：", "、".join(f"{k} {v}" for k, v in counts.items() if v))
    print(f"移动 {moved} 个文件；报告：外脑构建/分类报告.md")


if __name__ == "__main__":
    main()
