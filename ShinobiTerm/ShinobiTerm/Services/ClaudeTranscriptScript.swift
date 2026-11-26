import Foundation

enum ClaudeTranscriptScript {
    static let source = #"""
import glob, json, os, re, subprocess, sys, time

CHUNK = 1 << 20
TIME_LIMIT = 3.0
MAX_TOTAL = 300000
TEXT_LIMIT = 8000
SUMMARY_LIMIT = 120
COMPACTED = "context compacted"
COMPACT_PREFIX = "This session is being continued from a previous conversation"
PEER_NOTE = "message from another Claude session"
SUMMARY_KEYS = ("description", "command", "file_path", "pattern", "query", "url", "skill", "prompt")
TYPE_RE = re.compile(rb'"type"\s*:\s*"(user|assistant|system|attachment)"')
CONTROL_RE = re.compile("[\x00-\x08\x0b-\x1f]")
REMINDER_RE = re.compile(r"<system-reminder>.*?</system-reminder>", re.S)
PASTED_RE = re.compile(r"</?pasted_content\b[^>]*>")
PEER_RE = re.compile(r"<(teammate-message|cross-session-message)[\s>/]")
SKIP_RE = re.compile(r"<(local-command-caveat|local-command-stdout|command-message|bash-stdout|task-notification)[\s>/]")
DEFAULT_CONFIG = os.path.expanduser("~/.claude")


def run(args):
    try:
        out = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=5).stdout
        return out.decode("utf-8", "replace")
    except Exception:
        return ""


def item(kind, text):
    return {"k": kind, "t": text}


def clean(text):
    return CONTROL_RE.sub("", text)


def clip(text):
    if len(text) <= TEXT_LIMIT:
        return text
    return text[:TEXT_LIMIT] + "\n\u2026 (+%d chars)" % (len(text) - TEXT_LIMIT)


def tag_body(text, name):
    match = re.search(r"<%s>(.*?)</%s>" % (name, name), text, re.S)
    return match.group(1).strip() if match else ""


def text_blocks(content, with_images):
    if isinstance(content, str):
        return content
    parts = []
    for block in content if isinstance(content, list) else []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "text" and isinstance(block.get("text"), str):
            parts.append(block["text"])
        elif with_images and block.get("type") == "image":
            parts.append("[image]")
    return "\n".join(parts)


def from_human(origin):
    return not isinstance(origin, dict) or origin.get("kind") == "human"


def spoken_items(obj, raw):
    text = clean(REMINDER_RE.sub("", raw)).strip()
    if obj.get("isCompactSummary") or text.startswith(COMPACT_PREFIX):
        return [item("note", COMPACTED)]
    if not text:
        return []
    if PEER_RE.search(text):
        return [item("note", PEER_NOTE)]
    if "<command-name>" in text:
        name = tag_body(text, "command-name")
        if not name.startswith("/"):
            name = "/" + name
        return [item("user", clip((name + " " + tag_body(text, "command-args")).strip()))]
    if text.startswith("<bash-input>"):
        return [item("user", clip("! " + tag_body(text, "bash-input")))]
    if SKIP_RE.match(text):
        return []
    text = PASTED_RE.sub("", text).strip()
    return [item("user", clip(text))] if text else []


def tool_summary(block):
    name = block.get("name") if isinstance(block.get("name"), str) else "?"
    if name.startswith("mcp__") and "__" in name[5:]:
        name = ".".join(name[5:].split("__", 1))
    data = block.get("input") if isinstance(block.get("input"), dict) else {}
    for key in SUMMARY_KEYS:
        value = data.get(key)
        if isinstance(value, str) and clean(value).strip():
            line = clean(value).strip().splitlines()[0]
            if len(line) > SUMMARY_LIMIT:
                line = line[:SUMMARY_LIMIT] + "\u2026"
            return clean(name) + "  " + line
    return clean(name)


def assistant_items(obj, content):
    if obj.get("isApiErrorMessage"):
        text = clean(text_blocks(content, False)).strip()
        return [item("note", text)] if text else []
    if isinstance(content, str):
        content = [{"type": "text", "text": content}]
    items = []
    for block in content if isinstance(content, list) else []:
        if not isinstance(block, dict):
            continue
        if block.get("type") == "text" and isinstance(block.get("text"), str):
            text = clean(block["text"]).strip()
            if text:
                items.append(item("assistant", clip(text)))
        elif block.get("type") == "tool_use":
            items.append(item("tool", tool_summary(block)))
    return items


def convert(obj):
    if obj.get("isSidechain") or obj.get("isMeta"):
        return []
    kind = obj.get("type")
    if kind == "system":
        return [item("note", COMPACTED)] if obj.get("subtype") == "compact_boundary" else []
    message = obj.get("message")
    content = message.get("content") if isinstance(message, dict) else None
    if kind == "user":
        return spoken_items(obj, text_blocks(content, True)) if from_human(obj.get("origin")) else []
    if kind == "attachment":
        data = obj.get("attachment")
        if (isinstance(data, dict) and data.get("type") == "queued_command"
                and data.get("commandMode") == "prompt" and from_human(data.get("origin"))):
            return spoken_items(obj, text_blocks(data.get("prompt"), True))
        return []
    if kind == "assistant":
        return assistant_items(obj, content)
    return []


def line_items(raw):
    if not TYPE_RE.search(raw):
        return []
    try:
        obj = json.loads(raw)
    except Exception:
        return []
    return convert(obj) if isinstance(obj, dict) else []


def read_page(path, before, limit):
    deadline = time.time() + TIME_LIMIT
    limit = max(1, limit)
    size = os.path.getsize(path)
    end = size if before < 0 or before > size else before
    collected = []
    chars = 0
    start = scan = pos = end
    carry = b""
    stopped = timed_out = False
    with open(path, "rb") as f:
        tail_partial = False
        if end == size and end > 0:
            f.seek(end - 1)
            tail_partial = f.read(1) != b"\n"
        while pos > 0 and not stopped:
            if scan < end and time.time() > deadline:
                timed_out = True
                break
            count = min(CHUNK, pos)
            pos -= count
            f.seek(pos)
            parts = (f.read(count) + carry).split(b"\n")
            carry = parts.pop(0) if pos > 0 else b""
            offset = pos + len(carry) + 1 if pos > 0 else 0
            offsets = []
            for part in parts:
                offsets.append(offset)
                offset += len(part) + 1
            for index in range(len(parts) - 1, -1, -1):
                line = parts[index]
                if not line:
                    continue
                if tail_partial:
                    tail_partial = False
                    end = start = scan = offsets[index]
                    continue
                items = line_items(line)
                if items:
                    merged = items == [item("note", COMPACTED)] and collected and collected[-1] == items[0]
                    if not merged:
                        total = sum(len(entry["t"]) for entry in items)
                        if collected and (len(collected) + len(items) > limit or chars + total > MAX_TOTAL):
                            stopped = True
                            break
                        collected.extend(reversed(items))
                        chars += total
                    start = offsets[index]
                scan = offsets[index]
    if timed_out:
        start = scan
    elif not stopped:
        start = 0
    return {"start": start, "end": end, "atStart": start == 0, "entries": list(reversed(collected))}


def config_dirs(pids):
    dirs = {}
    if not pids:
        return dirs
    for line in run(["ps", "eww", "-o", "pid=,command=", "-p", ",".join(pids)]).splitlines():
        words = line.split()
        if not words:
            continue
        found = [w[len("CLAUDE_CONFIG_DIR="):] for w in words[1:] if w.startswith("CLAUDE_CONFIG_DIR=")]
        dirs[words[0]] = os.path.expanduser(found[-1]) if found and found[-1] else DEFAULT_CONFIG
    return dirs


def pick_session(candidates):
    def rank(candidate):
        info = candidate[1]
        updated = info.get("updatedAt")
        return (info.get("kind") == "interactive", updated if isinstance(updated, (int, float)) else 0)
    return max(candidates, key=rank) if candidates else None


def registered_session(pids, dirs):
    candidates = []
    for pid in pids:
        path = os.path.join(dirs.get(pid, DEFAULT_CONFIG), "sessions", pid + ".json")
        try:
            with open(path, "rb") as f:
                info = json.load(f)
        except Exception:
            continue
        if isinstance(info, dict) and isinstance(info.get("sessionId"), str):
            candidates.append((dirs.get(pid, DEFAULT_CONFIG), info))
    return pick_session(candidates)


def project_name(cwd):
    return re.sub(r"[^A-Za-z0-9]", "-", cwd)


def process_cwd(pid):
    proc = "/proc/%s/cwd" % pid
    if os.path.exists(proc):
        try:
            return os.readlink(proc)
        except OSError:
            return ""
    for line in run(["lsof", "-a", "-d", "cwd", "-p", pid, "-Fn"]).splitlines():
        if line.startswith("n"):
            return line[1:]
    return ""


def newest_transcript(folder):
    paths = [p for p in glob.glob(os.path.join(glob.escape(folder), "*.jsonl"))
             if not os.path.basename(p).startswith("agent-")]
    return max(paths, key=os.path.getmtime) if paths else None


def locate(target):
    tty = run(["tmux", "display-message", "-p", "-t", target, "#{pane_tty}"]).strip()
    if not tty:
        return {"status": "error", "message": "pane not found"}
    name = tty[5:] if tty.startswith("/dev/") else tty
    pids = [p for p in run(["ps", "-o", "pid=", "-t", name]).split() if p.isdigit()]
    dirs = config_dirs(pids)
    found = registered_session(pids, dirs)
    if found:
        config, info = found
        pattern = os.path.join(glob.escape(config), "projects", "*", glob.escape(info["sessionId"]) + ".jsonl")
        paths = glob.glob(pattern)
        if not paths:
            return {"status": "no_transcript"}
        return {"status": "ok", "sessionId": info["sessionId"], "path": max(paths, key=os.path.getmtime)}
    claude = []
    for line in run(["ps", "-o", "pid=,comm=", "-t", name]).splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and os.path.basename(parts[1].strip()) == "claude":
            claude.append(parts[0])
    if not claude:
        return {"status": "no_claude"}
    for pid in claude:
        cwd = process_cwd(pid)
        if not cwd:
            continue
        path = newest_transcript(os.path.join(dirs.get(pid, DEFAULT_CONFIG), "projects", project_name(cwd)))
        if path:
            return {"status": "ok", "sessionId": os.path.basename(path)[:-len(".jsonl")], "path": path}
    return {"status": "no_transcript"}


def main():
    try:
        target, before, limit = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
        result = locate(target)
        if result["status"] == "ok":
            path = result.pop("path")
            result.update(read_page(path, before, limit))
    except Exception as error:
        result = {"status": "error", "message": "%s: %s" % (type(error).__name__, error)}
    sys.stdout.buffer.write(json.dumps(result, ensure_ascii=False).encode("utf-8", "replace") + b"\n")


if __name__ == "__main__":
    main()
"""#
}
