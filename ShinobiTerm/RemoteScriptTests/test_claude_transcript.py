import json
import os
import subprocess
import sys
import tempfile
import types
import unittest

SWIFT_SOURCE = os.path.join(
    os.path.dirname(os.path.abspath(__file__)), "..", "ShinobiTerm", "Services", "ClaudeTranscriptScript.swift"
)


def script_source():
    with open(SWIFT_SOURCE, encoding="utf-8") as f:
        swift = f.read()
    return swift.split('#"""\n', 1)[1].split('"""#', 1)[0]


def load_script():
    module = types.ModuleType("claude_transcript")
    exec(compile(script_source(), "claude_transcript", "exec"), module.__dict__)
    return module


script = load_script()


def user(content, **flags):
    return dict({"type": "user", "message": {"role": "user", "content": content}}, **flags)


def assistant(blocks, **flags):
    return dict({"type": "assistant", "message": {"role": "assistant", "content": blocks}}, **flags)


def queued(prompt, mode="prompt", origin={"kind": "human"}):
    data = {"type": "queued_command", "commandMode": mode, "prompt": prompt}
    if origin is not None:
        data["origin"] = origin
    return {"type": "attachment", "attachment": data}


def text(value):
    return {"type": "text", "text": value}


def tool(name, **arguments):
    return {"type": "tool_use", "id": "t", "name": name, "input": arguments}


def encode(obj):
    return (json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")


class ConversionTests(unittest.TestCase):
    def items(self, obj):
        return script.line_items(encode(obj).rstrip(b"\n"))

    def test_user_string_and_blocks(self):
        self.assertEqual(self.items(user("  hello  ")), [{"k": "user", "t": "hello"}])
        blocks = [text("a"), {"type": "image", "source": {}}, {"type": "tool_result", "content": "x"}, text("b")]
        self.assertEqual(self.items(user(blocks)), [{"k": "user", "t": "a\n[image]\nb"}])
        self.assertEqual(self.items(user([{"type": "tool_result", "content": "only"}])), [])

    def test_user_drops_system_reminder_and_empty(self):
        self.assertEqual(self.items(user("<system-reminder>\nnote\n</system-reminder>\n")), [])
        self.assertEqual(
            self.items(user("ask<system-reminder>x</system-reminder> ")), [{"k": "user", "t": "ask"}]
        )

    def test_flags_drop_lines(self):
        self.assertEqual(self.items(user("x", isMeta=True)), [])
        self.assertEqual(self.items(assistant([text("x")], isSidechain=True)), [])
        self.assertEqual(self.items({"type": "attachment", "message": {"content": "x"}}), [])
        self.assertEqual(self.items({"type": "file-history-snapshot", "snapshot": {"type": "user"}}), [])

    def test_slash_command(self):
        body = "<command-message>review</command-message>\n<command-name>/review</command-name>\n<command-args>42</command-args>"
        self.assertEqual(self.items(user(body)), [{"k": "user", "t": "/review 42"}])
        bare = "<command-name>clear</command-name>\n<command-args></command-args>"
        self.assertEqual(self.items(user(bare)), [{"k": "user", "t": "/clear"}])

    def test_bash_input(self):
        self.assertEqual(self.items(user("<bash-input>ls -la</bash-input>")), [{"k": "user", "t": "! ls -la"}])

    def test_skipped_tags(self):
        for tag in ["local-command-caveat", "local-command-stdout", "command-message", "bash-stdout", "task-notification"]:
            self.assertEqual(self.items(user("<%s>x</%s>" % (tag, tag))), [], tag)

    def test_pasted_content_keeps_body(self):
        body = '<pasted_content id="p1">\nline one\nline two\n</pasted_content>'
        self.assertEqual(self.items(user(body)), [{"k": "user", "t": "line one\nline two"}])

    def test_compaction_notes(self):
        note = [{"k": "note", "t": "context compacted"}]
        self.assertEqual(self.items(user("summary", isCompactSummary=True)), note)
        self.assertEqual(
            self.items(user("This session is being continued from a previous conversation that ran out")), note
        )
        self.assertEqual(self.items({"type": "system", "subtype": "compact_boundary", "content": "c"}), note)
        self.assertEqual(self.items({"type": "system", "subtype": "turn_duration", "durationMs": 5}), [])

    def test_queued_prompt_from_human_becomes_user(self):
        self.assertEqual(self.items(queued("typed while busy")), [{"k": "user", "t": "typed while busy"}])
        self.assertEqual(self.items(queued([text("a"), text("b")], origin=None)), [{"k": "user", "t": "a\nb"}])

    def test_other_attachments_are_dropped(self):
        self.assertEqual(self.items(queued("done", mode="task-notification")), [])
        self.assertEqual(self.items(queued("auto", origin={"kind": "task"})), [])
        self.assertEqual(self.items({"type": "attachment", "attachment": {"type": "file", "prompt": "x"}}), [])
        self.assertEqual(self.items(dict(queued("x"), isSidechain=True)), [])

    def test_user_line_origin(self):
        self.assertEqual(self.items(user("auto", origin={"kind": "task-notification"})), [])
        self.assertEqual(self.items(user("typed", origin={"kind": "human"})), [{"k": "user", "t": "typed"}])
        self.assertEqual(self.items(user("legacy")), [{"k": "user", "t": "legacy"}])

    def test_message_from_another_session_becomes_note(self):
        note = [{"k": "note", "t": "message from another Claude session"}]
        self.assertEqual(self.items(user('<teammate-message teammate_id="lead">\n' + "w" * 3000 + "\n</teammate-message>")), note)
        self.assertEqual(self.items(user('intro <cross-session-message from="x">hi</cross-session-message>')), note)
        self.assertEqual(self.items(queued("<cross-session-message>hi</cross-session-message>")), note)

    def test_api_error_becomes_note(self):
        line = assistant([text("API Error: 529 overloaded")], isApiErrorMessage=True)
        self.assertEqual(self.items(line), [{"k": "note", "t": "API Error: 529 overloaded"}])

    def test_assistant_blocks_in_order(self):
        line = assistant([
            {"type": "thinking", "thinking": "hidden"},
            text("  first  "),
            tool("Bash", command="make test", description="Run tests"),
            text(" "),
            tool("mcp__srv__do_thing", query="find\nsecond line"),
            tool("Read", file_path="/tmp/a.txt"),
            tool("Agent", prompt="p", description="sub"),
            tool("Skill", skill="tdd", args="x"),
            tool("NoInput"),
            {"type": "server_tool_use", "name": "x"},
        ])
        self.assertEqual(self.items(line), [
            {"k": "assistant", "t": "first"},
            {"k": "tool", "t": "Bash  Run tests"},
            {"k": "tool", "t": "srv.do_thing  find"},
            {"k": "tool", "t": "Read  /tmp/a.txt"},
            {"k": "tool", "t": "Agent  sub"},
            {"k": "tool", "t": "Skill  tdd"},
            {"k": "tool", "t": "NoInput"},
        ])

    def test_tool_summary_is_cut_at_120(self):
        [entry] = self.items(assistant([tool("Bash", command="x" * 200)]))
        self.assertEqual(entry["t"], "Bash  " + "x" * 120 + "…")

    def test_long_text_is_clipped(self):
        [entry] = self.items(user("y" * 8010))
        self.assertEqual(entry["t"], "y" * 8000 + "\n… (+10 chars)")
        [entry] = self.items(assistant([text("z" * 8000)]))
        self.assertEqual(entry["t"], "z" * 8000)

    def test_escape_and_control_characters_are_removed(self):
        [entry] = self.items(user("\x1b[31mred\x1b[0m\ttab\r\nnext\x07"))
        self.assertEqual(entry["t"], "[31mred[0m\ttab\nnext")
        [entry] = self.items(assistant([tool("Bash", description="\x1b[2Jclear")]))
        self.assertEqual(entry["t"], "Bash  [2Jclear")


class ReadPageTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.path = os.path.join(self.folder.name, "s.jsonl")
        self.saved = (script.CHUNK, script.TIME_LIMIT)

    def tearDown(self):
        script.CHUNK, script.TIME_LIMIT = self.saved
        self.folder.cleanup()

    def write(self, chunks):
        with open(self.path, "wb") as f:
            for chunk in chunks:
                f.write(chunk if isinstance(chunk, bytes) else encode(chunk))

    def conversation(self, turns):
        lines = []
        for n in range(turns):
            lines.append(user("question %d" % n))
            lines.append({"type": "attachment", "attachment": {"type": "user"}})
            lines.append(assistant([text("answer %d" % n), tool("Bash", command="echo %d" % n), tool("Read", file_path="/f%d" % n)]))
            lines.append({"type": "system", "subtype": "turn_duration"})
        return lines

    def expected(self, turns):
        result = []
        for n in range(turns):
            result += [
                {"k": "user", "t": "question %d" % n},
                {"k": "assistant", "t": "answer %d" % n},
                {"k": "tool", "t": "Bash  echo %d" % n},
                {"k": "tool", "t": "Read  /f%d" % n},
            ]
        return result

    def read_all(self, limit):
        pages = [script.read_page(self.path, -1, limit)]
        while not pages[-1]["atStart"]:
            pages.append(script.read_page(self.path, pages[-1]["start"], limit))
            self.assertLess(len(pages), 500)
        for newer, older in zip(pages, pages[1:]):
            self.assertEqual(older["end"], newer["start"])
        entries = []
        for page in reversed(pages):
            entries += page["entries"]
        return pages, entries

    def test_pages_join_without_gaps_or_duplicates(self):
        self.write(self.conversation(40))
        script.CHUNK = 97
        pages, entries = self.read_all(limit=7)
        self.assertGreater(len(pages), 2)
        self.assertTrue(all(len(page["entries"]) <= 7 for page in pages))
        self.assertEqual(entries, self.expected(40))
        self.assertEqual(pages[0]["end"], os.path.getsize(self.path))
        self.assertEqual(pages[-1]["start"], 0)

    def test_line_items_are_never_split_across_pages(self):
        self.write(self.conversation(10))
        script.CHUNK = 50
        pages, entries = self.read_all(limit=6)
        for page in pages:
            self.assertNotEqual(page["entries"][0]["k"], "tool")
            self.assertNotEqual(page["entries"][-1]["k"], "assistant")
        self.assertEqual(entries, self.expected(10))

    def test_single_read_with_big_chunk(self):
        self.write(self.conversation(5))
        page = script.read_page(self.path, -1, 120)
        self.assertTrue(page["atStart"])
        self.assertEqual(page["entries"], self.expected(5))

    def test_trailing_partial_line_is_dropped(self):
        complete = encode(user("done"))
        self.write([complete, b'{"type":"user","message":{"content":"half'])
        for chunk in (4, 1 << 20):
            script.CHUNK = chunk
            page = script.read_page(self.path, -1, 120)
            self.assertEqual(page["entries"], [{"k": "user", "t": "done"}])
            self.assertEqual(page["end"], len(complete))

    def test_broken_and_huge_lines_do_not_stop_reading(self):
        self.write([
            user("oldest"),
            b'{"type":"user","message":{"content":"broken\n',
            b"[1, 2, 3]\n",
            b'"type":"user"\n',
            user("h" * 300000),
            assistant([text("x" * 160000)]),
            b'\xff\xfe{"type":"assistant"}\n',
            user("newest"),
        ])
        script.CHUNK = 4096
        pages, entries = self.read_all(limit=120)
        self.assertEqual([entry["k"] for entry in entries], ["user", "user", "assistant", "user"])
        self.assertEqual(entries[0]["t"], "oldest")
        self.assertTrue(entries[1]["t"].endswith("(+292000 chars)"))
        self.assertEqual(entries[-1]["t"], "newest")

    def test_total_text_limit_stops_page(self):
        self.write([user("q%d " % n + "w" * 7990) for n in range(60)])
        page = script.read_page(self.path, -1, 120)
        self.assertFalse(page["atStart"])
        self.assertLessEqual(sum(len(entry["t"]) for entry in page["entries"]), 300000)
        self.assertEqual(len(page["entries"]), 37)
        _, entries = self.read_all(limit=120)
        self.assertEqual(len(entries), 60)

    def test_time_limit_returns_resumable_position(self):
        self.write(self.conversation(30))
        script.CHUNK = 64
        script.TIME_LIMIT = -1
        pages, entries = self.read_all(limit=120)
        self.assertGreater(len(pages), 10)
        self.assertEqual(entries, self.expected(30))

    def test_queued_prompts_keep_file_order(self):
        self.write([
            user("first"),
            assistant([text("working"), tool("Bash", command="make")]),
            queued("while busy"),
            queued("ignored", mode="task-notification"),
            assistant([text("done")]),
            queued("second busy"),
            user("last"),
        ])
        script.CHUNK = 40
        _, entries = self.read_all(limit=2)
        self.assertEqual([entry["t"] for entry in entries if entry["k"] == "user"], ["first", "while busy", "second busy", "last"])
        self.assertEqual([entry["k"] for entry in entries], ["user", "assistant", "tool", "user", "assistant", "user", "user"])

    def test_compaction_pair_becomes_one_note(self):
        self.write([
            user("before"),
            {"type": "system", "subtype": "compact_boundary"},
            {"type": "attachment"},
            user("summary", isCompactSummary=True),
            user("after"),
        ])
        page = script.read_page(self.path, -1, 120)
        self.assertEqual([entry["t"] for entry in page["entries"]], ["before", "context compacted", "after"])


class LocateHelperTests(unittest.TestCase):
    def test_project_name_replaces_non_alphanumerics(self):
        self.assertEqual(script.project_name("/Users/a/my_app.v2"), "-Users-a-my-app-v2")

    def test_pick_session_prefers_interactive_then_newest(self):
        candidates = [
            ("c", {"sessionId": "bg", "kind": "bg", "updatedAt": 900}),
            ("c", {"sessionId": "old", "kind": "interactive", "updatedAt": 100}),
            ("c", {"sessionId": "new", "kind": "interactive", "updatedAt": 200}),
        ]
        self.assertEqual(script.pick_session(candidates)[1]["sessionId"], "new")
        self.assertEqual(script.pick_session(candidates[:1])[1]["sessionId"], "bg")
        self.assertIsNone(script.pick_session([]))

    def test_newest_transcript_skips_agent_files(self):
        with tempfile.TemporaryDirectory() as folder:
            for name, mtime in [("a.jsonl", 100), ("agent-x.jsonl", 300), ("b.jsonl", 200), ("c.txt", 400)]:
                path = os.path.join(folder, name)
                open(path, "w").close()
                os.utime(path, (mtime, mtime))
            self.assertEqual(os.path.basename(script.newest_transcript(folder)), "b.jsonl")


class MainTests(unittest.TestCase):
    def test_unknown_pane_returns_one_json_object(self):
        output = subprocess.run(
            [sys.executable, "-c", script_source(), "=shinobi-test-no-such-session:", "-1", "120"],
            stdout=subprocess.PIPE, check=True,
        ).stdout.decode("utf-8")
        self.assertEqual(len(output.strip().splitlines()), 1)
        self.assertIn(json.loads(output)["status"], ("error", "no_claude"))

    def test_bad_arguments_return_error(self):
        output = subprocess.run(
            [sys.executable, "-c", script_source()], stdout=subprocess.PIPE, check=True
        ).stdout.decode("utf-8")
        self.assertEqual(json.loads(output)["status"], "error")


if __name__ == "__main__":
    unittest.main()
