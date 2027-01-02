# -*- coding: utf-8 -*-
"""「我的外脑」构建配置：路径、年度映射、分类规则。"""

import os
import re

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
REPO_ROOT = os.path.abspath(os.path.join(BASE_DIR, "..", ".."))

# 输入：读书笔记 PDF 所在目录
PDF_DIR = os.path.join(REPO_ROOT, "读书笔记")
# 输入：Word 版读书笔记（优先源）
WORD_DIR = os.path.join(PDF_DIR, "读书笔记word版")

# 输出：外脑构建目录
OUT_DIR = os.path.join(REPO_ROOT, "外脑构建")
ATOMIC_DIR = os.path.join(OUT_DIR, "原子笔记")        # 唯一中间产物
ASSETS_POOL = os.path.join(OUT_DIR, "assets_pool")    # 从 PDF 提取的图片
REPORT_DIR = OUT_DIR                                  # 报告/覆盖文件放根下
PACKAGE_DIR = os.path.join(OUT_DIR, "我的外脑.qwproj")

WORK_NAME = "我的外脑"
WORK_ID = "work_second_brain"
RESEARCH_ID = "res_second_brain"

# 年度映射：按 PDF 文件名前两位编号
YEAR_LABEL = {
    "01": "2015前",
    "02": "2015",
    "03": "2015",
    "04": "2016",
    "05": "2017",
    "06": "2018",
    "07": "2019",
    "08": "2019-2020",
    "09": "2021-2022",
}
# created 用的基准年（跨年册取起始年）
YEAR_BASE = {
    "01": 2014, "02": 2015, "03": 2015, "04": 2016, "05": 2017,
    "06": 2018, "07": 2019, "08": 2019, "09": 2021,
}

# 分类体系（≤5）
CAT_READING = "读书笔记"
CAT_THOUGHT = "心得笔记"
CAT_STUDY = "日常学习"
CAT_COLLECT = "收录"
CAT_PENDING = "待定"
CATEGORIES = [CAT_READING, CAT_THOUGHT, CAT_STUDY, CAT_COLLECT]

# 原始 TOC“部分”名 → 分类（step1 初判 + step2 兜底）
PART_MAP = {
    "书海拾贝": CAT_READING,
    "读书笔记": CAT_READING,   # 第一册旧划分
    "心海泛花": CAT_THOUGHT,
    "点滴穿石": CAT_THOUGHT,   # 第一册旧划分
    "随想自书": CAT_THOUGHT,   # 第一册旧划分
    "好言好语": CAT_COLLECT,
}

# 标题关键词覆盖（仅作用于非“书目”类笔记）：技术操作 → 日常学习
TECH_KEYWORDS = [
    "路由", "会计分录", "记账", "Lightroom", "lightroom", "后期", "设置",
    "题解", "安装", "软件", "网络", "排版", "扫描", "修图", "磨皮", "调色",
    "测光", "构图", "虚化", "对焦", "知识图谱", "思维导图", "公式", "题库",
]
# 感悟词 → 心得笔记（优先于技术词，如“摄影日记”仍是心得）
THOUGHT_KEYWORDS = [
    "心得", "感悟", "随笔", "随想", "日记", "随记", "杂感", "思考",
    "启示", "体会", "人生", "专栏", "专拦", "警示",
]

# 笔记边界正则
RE_VOLUME = re.compile(r"^(\d{2})")
RE_PART = re.compile(r"^第\s*[一二三四五六七八九十百0-9]+\s*部分[:：\s]*(.*)$")
RE_BOOK = re.compile(r"^(?:\d+[\.、)]\s*)?(?:书目|书札)\s*(\d+)\s*[:：]\s*(.*)$")
RE_NOTE = re.compile(r"^(?:\d+[\.、)]\s*)?NOTE\s*(\d*)\s*[:：#]?\s*(.*)$", re.IGNORECASE)
# 字体映射损坏册（08/09）的结构锚点
RE_TITLE_LINE = re.compile(r"^书名\s*[:：]\s*(.*)$")
RE_INFO_ANCHOR = re.compile(r"^基本信息\s*$")
# Word 版书目标题：`书目：<日期>《书名》`（08/09 册的 Heading 1）
RE_WORD_BOOK = re.compile(r"^(?:书目|书札)\s*[:：]\s*(.+)")
RE_GARBAGE = re.compile(r"^[\W_]{4,}$")          # 纯符号行（坏字体标题残骸）
RE_TRAIL_DATE = re.compile(r"[-—–]\s*\d{4}\s*年.*$")  # 标题尾部日期，如“-2019 年5 月21 日”
RE_CHAPTER = re.compile(r"^第\s*[一二三四五六七八九十百0-9]+\s*[章节篇讲]\s*[:：]?")
RE_TOC_DOTS = re.compile(r"\.{6,}")           # 目录行点线
RE_TRAIL_DOTS = re.compile(r"\.{4,}\s*\d*\s*$")  # 标题尾部点线与页码
RE_DATE_IN_TITLE = re.compile(r"(\d{4})\s*[^\d\s]{1,3}\s*(\d{1,2})\s*[^\d\s]{1,3}\s*(\d{1,2})")
RE_PURE_NUM = re.compile(r"^\s*\d{1,4}\s*$")  # 纯页码行

# 图片过滤
MIN_IMG_SIZE = 64  # 像素，小于此视为装饰图

# 页眉/页脚过滤带（pt）：页面顶部/底部该范围内视为页眉页脚
HEADER_BAND = 55
FOOTER_BAND = 55

# 项目符号 / Wingdings 私有区 / 缺字占位（PDF 排版符号，非正文文字）
SYMBOL_CHARS = "⁃❖•§¡¿●○■□▯▪◦·–—□"
_PUA = "\uF000-\uF0FF"
RE_SYMBOL_ONLY = re.compile(r"^[\s" + _PUA + re.escape(SYMBOL_CHARS) + r"\*]+$")
RE_BULLET_PREFIX = re.compile(r"^[\s" + _PUA + re.escape(SYMBOL_CHARS) + r"]+\s*")
# 孤立编号行（如 "2." 单独一行）
RE_ORPHAN_NUMBER = re.compile(r"^\d{1,3}[.)、]$")
# 有序编号行（排除 1.5 这类小数）
RE_ORDERED_LINE = re.compile(r"^(\d{1,3})[.)、](?!\d)\s*(?=\S)")
# 行首双编号（如 "2. 3. 历史的作用"），只保留后一个
RE_DOUBLE_NUMBER = re.compile(r"^(\d{1,2})[.)、]\s+(\d{1,2})[.)、]\s*(?=[\u4e00-\u9fffA-Za-z])")

# 乱码前缀（ASCII 标点/拉丁-1 符号/私有区）后紧跟中文，如 '!"#$%&\'()* 基本信息'
_GARBLE_PUNCT = "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~"
_GARBLE_EXTRA = "¤¥¦§¨©ª«¬®¯°±²³´µ¶·¸¹º»¼½¾¿×÷"
RE_GARBLED_PREFIX = re.compile(
    "^[" + re.escape(_GARBLE_PUNCT + _GARBLE_EXTRA) + "\u00A0-\u00FF" + _PUA + r"]{3,}\s*(?=[\u4e00-\u9fff])")

# 句末标点：行尾出现这些时视为段落结束（冒号不结束，后文通常是同段字段值或列表引导）
SENTENCE_END = "。！？；.!?;”」）】…"

# 资料元数据字段行（来源/出版社/作者…）：每个字段独立成段，不与上一段粘连
RE_FIELD_LINE = re.compile(r"^(?:来源|出版社|阅读日期|作者|书名|译者|版次|页数|定价|出版年|ISBN)(?:\s*[:：]|\s+)")
