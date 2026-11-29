import functools
import hashlib
from contextlib import chdir
import json
import os
from pathlib import Path
import re
import sqlite3
import sys

BASE = Path(__file__).resolve().parent / "runtime"
sys.path.insert(0, str(BASE / "packages"))
sys.dont_write_bytecode = True
os.environ.setdefault("OMP_NUM_THREADS", "2")
CACHE_FILE = Path(os.environ.get("LOCALAPPDATA") or BASE.parent) / "CodexPluginChinese" / "translations-v2.sqlite3"
HAN = r"\u3400-\u9fff"
CHINESE_SPANS = re.compile(r"([" + HAN + r"，。！？：；、【】（）《》“”]+)")
ENGLISH_WORDS = re.compile(r"[A-Za-z]+(?:['’\-][A-Za-z]+)*")
PRODUCT_NAMES = {"Google Drive", "Google Calendar", "Google Docs", "Google Sheets", "Google Slides",
                 "Microsoft Word", "Microsoft Excel", "Visual Studio Code", "ChatGPT Work"}

PHRASES = {
    "Draw and diagram with agents": "和 AI 一起绘图、制作示意图。",
    "draw a sequence diagram of what happens when a user logs in": "画一张时序图，展示用户登录时各环节的交互。",
    "wireframe a login screen for a mobile app": "给手机 App 画一个登录页面草图。",
    "build a reference board of Art Deco poster designs": "收集装饰艺术风格（Art Deco）的海报，做成一块参考板。",
    "Read and manage Gmail": "阅读和管理 Gmail 邮件。",
    "Drive, Docs, Sheets or Slides": "使用 Google 云端硬盘、文档、表格或幻灯片。",
    "Manage Google Calendar events": "管理 Google 日历日程。",
    "Triage PRs, issues, CI, and publish flows": "整理拉取请求和问题，检查持续集成，处理发布流程。",
    "Interactive, Read, Write": "交互、读取、写入",
    "Interactive": "交互",
    "Read": "读取",
    "Write": "写入",
    "Search": "搜索",
    "Export": "导出",
    "Productivity": "效率工具",
    ("Bring an infinite canvas into Codex and ChatGPT. You and your agent can work together "
     "to draw, diagram, annotate, and iterate on your tldraw.com files. Draw sketches and have "
     "Codex turn them into functional code. Have ChatGPT diagram complex topics onto the canvas "
     "for you to review. Collaborate to design and annotate wireframes and screenshots for an "
     "app you're working on."):
        "在 Codex 和 ChatGPT 中打开一块无限画布。你和 AI 可以一起绘图、制作示意图、添加批注，"
        "并反复修改 tldraw.com 文件。你可以先画草图，再让 Codex 把草图实现为能运行的代码。"
        "也可以让 ChatGPT 用图解说明复杂主题，或者一起设计应用线框图、给截图加批注。",
    ("tldraw puts an infinite canvas in Codex and ChatGPT. Have your agent diagram your codebase "
     "or any process. Sketch a wireframe and have Codex turn it into an app. Pull in screenshots, "
     "annotate them, and ask your agent to update your project. Bring in your data and have ChatGPT "
     "visualise it on the canvas. And everything links to your files on tldraw.com."):
        "在 Codex 和 ChatGPT 的无限画布上，让 AI 绘制代码结构或流程图。先画界面线框图，再让 Codex "
        "把它做成应用。也可以导入截图、添加批注，请 AI 据此修改项目。导入数据后，ChatGPT "
        "可以在画布上将数据可视化。画布内容都链接到你的 tldraw.com 文件。",
    ("Draw and diagram on a tldraw canvas with the tldraw plugin. Use when the user asks for a "
     "diagram, flowchart, sequence diagram, state machine, mindmap, sketch, or board, gives you "
     "mermaid to draw, or wants to edit shapes on a canvas."):
        "用 tldraw 在画布上绘制示意图、流程图、时序图、状态机、思维导图、草图或看板。"
        "也可以把 Mermaid 描述画成图，或编辑画布上的图形。",
}


@functools.cache
def load_model():
    import ctranslate2
    import sentencepiece

    tokenizer_path = next((BASE / "model").rglob("sentencepiece.model"))
    model_path = next((BASE / "model").rglob("model.bin")).parent
    tokenizer = sentencepiece.SentencePieceProcessor(model_proto=tokenizer_path.read_bytes())
    # Some native Windows builds open narrow paths. A relative model path also works
    # when the containing app folder or the Windows account name includes Chinese.
    with chdir(BASE):
        translator = ctranslate2.Translator(str(model_path.relative_to(BASE)), device="cpu", intra_threads=2)
    return tokenizer, translator


@functools.cache
def open_cache():
    try:
        CACHE_FILE.parent.mkdir(parents=True, exist_ok=True)
        db = sqlite3.connect(CACHE_FILE, timeout=0.2)
        db.execute("CREATE TABLE IF NOT EXISTS translations (digest BLOB PRIMARY KEY, text TEXT NOT NULL)")
        return db
    except (OSError, sqlite3.Error):
        return None


def translate_english(text):
    tokenizer, translator = load_model()
    sentences = re.split(r"(?<=[.!?])\s+", text)
    chunks = []
    for sentence in sentences:
        tokens = tokenizer.encode(sentence, out_type=str)
        # The inference engine otherwise truncates very long inputs.
        while len(tokens) > 160:
            cut = next((i for i in range(160, 120, -1) if tokens[i].startswith("▁")), 160)
            chunks.append(tokens[:cut])
            tokens = tokens[cut:]
        if tokens:
            chunks.append(tokens)
    if not chunks:
        return text
    results = translator.translate_batch(chunks, beam_size=3, max_batch_size=384,
                                         batch_type="tokens", max_decoding_length=400)
    result = "".join(tokenizer.decode(row.hypotheses[0]) for row in results).replace("▁", " ")
    result = re.sub(r"(?<=[" + HAN + r"]),\s*|,\s*(?=[" + HAN + r"])", "，", result)
    return re.sub(r" +(?=[" + HAN + r"，。！？])", "", result).strip() or text


def translate_line(line):
    if not re.search("[" + HAN + "]", line):
        return translate_english(line) if ENGLISH_WORDS.search(line) else line
    parts = CHINESE_SPANS.split(line)
    for i in range(0, len(parts), 2):
        segment = parts[i].strip()
        words = ENGLISH_WORDS.findall(segment)
        if segment in PHRASES:
            parts[i] = parts[i].replace(segment, PHRASES[segment], 1)
        elif (len(words) >= 2 and segment.rstrip(".!?") not in PRODUCT_NAMES
              and not all(word.isupper() for word in words)
              and not re.fullmatch(r"(?:https?://)?[\w.-]+\.\w+(?:/\S*)?", segment)):
            parts[i] = parts[i].replace(segment, translate_english(segment), 1)
    return "".join(parts)


@functools.lru_cache(maxsize=512)
def translate(source):
    if source in PHRASES:
        return PHRASES[source]
    if not ENGLISH_WORDS.search(source):
        return source
    # Only the exact source text can hit this cache. The filename versions the model and rules.
    digest = hashlib.sha256(source.encode("utf-8")).digest()
    db = open_cache()
    if db is not None:
        try:
            hit = db.execute("SELECT text FROM translations WHERE digest=?", (digest,)).fetchone()
            if hit:
                return hit[0]
        except sqlite3.Error:
            pass
    result = "\n".join(translate_line(line) for line in source.split("\n"))
    if db is not None and len(result) <= 16384:
        try:
            with db:
                db.execute("INSERT OR IGNORE INTO translations VALUES (?, ?)", (digest, result))
                db.execute("DELETE FROM translations WHERE rowid <= "
                           "(SELECT rowid FROM translations ORDER BY rowid DESC LIMIT 1 OFFSET 512)")
        except sqlite3.Error:
            pass
    return result


def serve():
    for line in sys.stdin:
        try:
            output = []
            for row in json.loads(line):
                try:
                    output.append({"label": row["label"], "zh": translate(row["source"])})
                except Exception as error:
                    output.append({"label": row["label"], "zh": row["source"], "error": str(error)})
            print(json.dumps({"rows": output}, ensure_ascii=False), flush=True)
        except Exception as error:
            print(json.dumps({"error": str(error)}, ensure_ascii=False), flush=True)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8", line_buffering=True)
    sys.stdin.reconfigure(encoding="utf-8")
    serve()

