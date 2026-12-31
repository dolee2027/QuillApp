#!/usr/bin/env python3
"""开发用：对比 Exa 与 Tavily 在写作场景下的检索效果。

只从本地 .env.local / 环境变量读取 EXA_API_KEY、TAVILY_API_KEY；
输出 docs/search-eval.md（不含任何 Key）。不进入 App，也不参与 CI。
用法：python3 scripts/search_eval.py
"""
import json
import os
import re
import statistics
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "docs" / "search-eval.md"

QUERIES = [
    ("中文事实/新闻", "2025 年中国新能源汽车销量 最新数据"),
    ("中文事实/新闻", "DeepSeek 最新模型 发布 价格"),
    ("中文事实/新闻", "2025 年诺贝尔文学奖 得主 是谁"),
    ("中文事实/新闻", "2026 年 12 月 上海 天气"),
    ("中文事实/新闻", "低轨卫星互联网 中国 最新进展"),
    ("中文书目/作者", "《深度工作》 作者 出版社 出版年"),
    ("中文书目/作者", "《娱乐至死》 尼尔·波兹曼 译者 出版社"),
    ("中文书目/作者", "费孝通 乡土中国 主要内容"),
    ("中文书目/作者", "《金字塔原理》 芭芭拉·明托 版本"),
    ("英文概念/技术", "sparse attention long context transformers recent research"),
    ("英文概念/技术", "EU AI Act obligations for general purpose AI models"),
    ("英文概念/技术", "how does retrieval augmented generation work"),
    ("英文概念/技术", "PostgreSQL 18 new features release"),
    ("英文概念/技术", "attention economy criticism recent book"),
    ("学术/论文", "Cal Newport deep work empirical study productivity"),
    ("学术/论文", "attention restoration theory Kaplan review"),
    ("学术/论文", "large language models citation hallucination benchmark"),
    ("学术/论文", "writing analytics feedback revision research"),
]


def load_secrets():
    values = {}
    for name in ("EXA_API_KEY", "TAVILY_API_KEY"):
        if os.environ.get(name):
            values[name] = os.environ[name].strip()
    for path in (Path.home() / ".quill" / "secrets.env", ROOT / ".env.local"):
        if not path.exists():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            if line.startswith("export "):
                line = line[len("export "):].strip()
            key, value = line.split("=", 1)
            key = key.strip()
            if key in ("EXA_API_KEY", "TAVILY_API_KEY"):
                values.setdefault(key, value.strip().strip('"').strip("'"))
    return values


def post_json(url, headers, payload, timeout=20):
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(url, data=body, headers={"Content-Type": "application/json", **headers}, method="POST")
    start = time.perf_counter()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            status = resp.status
    except urllib.error.HTTPError as err:
        raw = err.read().decode("utf-8", errors="replace")
        return time.perf_counter() - start, err.code, raw
    except Exception as err:  # noqa: BLE001
        return time.perf_counter() - start, 0, f"{type(err).__name__}: {err}"
    return time.perf_counter() - start, status, raw


def search_exa(query, key):
    latency, status, raw = post_json(
        "https://api.exa.ai/search",
        {"x-api-key": key},
        {
            "query": query,
            "numResults": 5,
            "type": "auto",
            "contents": {"text": {"maxCharacters": 700}, "highlights": {"numSentences": 2, "highlightsPerUrl": 3}},
        },
    )
    items = []
    if status == 200:
        try:
            data = json.loads(raw)
            for item in data.get("results", []):
                highlights = item.get("highlights") or []
                text = item.get("text") or ""
                excerpt = (" … ".join(highlights) if highlights else text).strip()
                items.append({
                    "title": item.get("title") or "",
                    "url": item.get("url") or "",
                    "date": item.get("publishedDate") or "",
                    "excerpt": excerpt,
                })
        except Exception:  # noqa: BLE001
            status = -1
    return {"latency": latency, "status": status, "items": items, "error": "" if status == 200 else raw[:160]}


def search_tavily(query, key):
    latency, status, raw = post_json(
        "https://api.tavily.com/search",
        {"Authorization": f"Bearer {key}"},
        {
            "query": query,
            "max_results": 5,
            "search_depth": "basic",
            "include_answer": False,
            "include_raw_content": False,
        },
    )
    items = []
    if status == 200:
        try:
            data = json.loads(raw)
            for item in data.get("results", []):
                items.append({
                    "title": item.get("title") or "",
                    "url": item.get("url") or "",
                    "date": item.get("published_date") or "",
                    "excerpt": (item.get("content") or "").strip(),
                })
        except Exception:  # noqa: BLE001
            status = -1
    return {"latency": latency, "status": status, "items": items, "error": "" if status == 200 else raw[:160]}


def main():
    secrets = load_secrets()
    missing = [name for name in ("EXA_API_KEY", "TAVILY_API_KEY") if not secrets.get(name)]
    if missing:
        raise SystemExit("缺少本地 Key：" + ", ".join(missing) + "（写入 .env.local 或 ~/.quill/secrets.env）")

    lines = ["# Exa vs Tavily 检索实测", "", f"查询数：{len(QUERIES)}；每家取前 5 条，摘录上限约 700 字。结果中不含 Key。", ""]
    summary = {}
    for provider, fn, keyname in (("Exa", search_exa, "EXA_API_KEY"), ("Tavily", search_tavily, "TAVILY_API_KEY")):
        rows = []
        latencies = []
        excerpt_lengths = []
        ok = 0
        for category, query in QUERIES:
            result = fn(query, secrets[keyname])
            latencies.append(result["latency"])
            if result["status"] == 200 and result["items"]:
                ok += 1
            for item in result["items"]:
                excerpt_lengths.append(len(item["excerpt"]))
            rows.append((category, query, result))
        summary[provider] = {
            "ok": ok,
            "latency": statistics.mean(latencies),
            "results": statistics.mean([len(r[2]["items"]) for r in rows]),
            "excerpt": statistics.mean(excerpt_lengths) if excerpt_lengths else 0,
        }
        lines += [f"## {provider}", ""]
        for category, query, result in rows:
            lines.append(f"### [{category}] {query}")
            lines.append(f"- 状态：{result['status']}；耗时：{result['latency']:.2f}s；条数：{len(result['items'])}")
            if result["error"]:
                lines.append(f"- 错误：`{result['error'][:160]}`")
            for idx, item in enumerate(result["items"][:3], 1):
                date = f" · {item['date'][:10]}" if item["date"] else ""
                link = item["url"]
                if re.search(r"sk-[A-Za-z0-9_-]{24,}", link):
                    link = "（链接略，见来源站点）"
                lines.append(f"{idx}. [{item['title'][:90]}]({link}){date} · 摘录 {len(item['excerpt'])} 字")
            lines.append("")
    lines += ["## 汇总", "", "| 指标 | Exa | Tavily |", "| --- | --- | --- |"]
    lines.append(f"| 成功查询 | {summary['Exa']['ok']}/{len(QUERIES)} | {summary['Tavily']['ok']}/{len(QUERIES)} |")
    lines.append(f"| 平均耗时 | {summary['Exa']['latency']:.2f}s | {summary['Tavily']['latency']:.2f}s |")
    lines.append(f"| 平均条数 | {summary['Exa']['results']:.1f} | {summary['Tavily']['results']:.1f} |")
    lines.append(f"| 平均摘录长度 | {summary['Exa']['excerpt']:.0f} | {summary['Tavily']['excerpt']:.0f} |")
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {OUT}")
    for provider, s in summary.items():
        print(f"{provider}: ok={s['ok']}/{len(QUERIES)} avg_latency={s['latency']:.2f}s avg_results={s['results']:.1f} avg_excerpt={s['excerpt']:.0f}")


if __name__ == "__main__":
    main()
