#!/usr/bin/env python3
"""Sends one coding agent's hook event, trimmed and encrypted, to your Clawd relay on Cloudflare.

    clawd-relay.py                       Claude Code. Prints nothing.
    clawd-relay.py codex                 Codex. Prints nothing.
    clawd-relay.py antigravity <Event>   Antigravity, which expects an answer: this prints the one
                                         that changes nothing ({"decision":"allow"} before a tool,
                                         which hands the call on to Antigravity's own rules; {} otherwise).
    clawd-relay.py check <agent>         Says whether this machine can reach your relay and whether
                                         your Mac is listening, and shows that agent's figure on the
                                         island for a few seconds. With "quick", it only says.

It answers at once and sends from the background, so it never delays the agent, and it never
fails: whatever goes wrong, the session carries on as if there were no hook. Your prompts and
tool output are never sent; see the relay's README for what is.
"""
import json
import os
import re
import subprocess
import sys
import time
import urllib.request

RELAY = "__URL__/t/__TOPIC__"
KEY = "__KEY__"
# Ordinary tool calls go out at most this often per session (seconds). The relay's free plan
# allows 100,000 requests a day, so this only smooths out bursts.
QUIET = 3
# Tools whose every call matters: plans and todo lists, and questions put to you.
ALWAYS = ("TodoWrite", "TaskCreate", "TaskUpdate", "AskUserQuestion", "ExitPlanMode",
          "update_plan", "update_steps", "request_user_input", "ask_question")


def clip(value, length=100):
    return value[:length] if isinstance(value, str) else value


def title_from(transcript):
    """Claude Code records the session's title in its transcript; the newest is near the end."""
    try:
        with open(transcript, "rb") as f:
            f.seek(0, os.SEEK_END)
            f.seek(max(0, f.tell() - 300_000))
            tail = f.read().decode("utf-8", "ignore")
        # A name you gave the session wins over the one Claude came up with.
        found = (re.findall(r'"customTitle":("(?:[^"\\]|\\.)*")', tail)
                 or re.findall(r'"aiTitle":("(?:[^"\\]|\\.)*")', tail))
        return json.loads(found[-1]) if found else ""
    except Exception:
        return ""


def patch_headers(patch):
    """A Codex patch, cut down to the lines that say which files it touches."""
    lines = [line for line in patch.splitlines()
             if line.startswith(("*** Update File: ", "*** Add File: ", "*** Delete File: "))]
    return "\n".join(clip(line, 120) for line in lines[:10])


def steps(items, text_keys):
    """A plan or todo list: each item's text (shortened) and status."""
    kept = []
    for item in items[:16]:
        if isinstance(item, dict):
            text = next((item[k] for k in text_keys if isinstance(item.get(k), str)), "")
            kept.append({"content": clip(text, 90), "status": item.get("status", "pending")})
    return kept


def trimmed_input(tool, source):
    """The few arguments the island uses to label a tool call, and nothing else."""
    if not isinstance(source, dict):
        return {}
    kept = {}
    for key in ("description", "command", "cmd", "file_path", "notebook_path", "pattern", "query",
                "url", "skill", "subject", "taskId", "status", "advance", "start", "done",
                # Antigravity's arguments are capitalised.
                "CommandLine", "toolSummary", "TargetFile", "AbsolutePath", "Path", "File",
                "DirectoryPath", "Query", "Url", "Pattern", "Description"):
        if key in source:
            value = source[key]
            if isinstance(value, list):  # a Codex command as an argument list
                value = " ".join(str(part) for part in value)
            kept[key] = clip(value)
    if tool == "apply_patch":
        patch = source.get("command") or source.get("input") or source.get("patch") or ""
        if isinstance(patch, list):
            patch = patch[-1] if patch else ""
        kept = {"command": patch_headers(patch)} if isinstance(patch, str) else {}
    for key in ("todos", "items"):
        if isinstance(source.get(key), list):
            kept[key] = steps(source[key], ("content", "subject"))
    if isinstance(source.get("plan"), list):  # Codex's plan: [{"step", "status"}]
        kept["plan"] = [{"step": s["content"], "status": s["status"]} for s in steps(source["plan"], ("step",))]
    if isinstance(source.get("steps"), list):  # Antigravity's step list: [{"title", "status"}]
        kept["steps"] = [{"title": s["content"], "status": s["status"]} for s in steps(source["steps"], ("title",))]
    if isinstance(source.get("focus"), str):  # Antigravity's line about what it is on
        kept["focus"] = clip(source["focus"])
    questions = source.get("questions")
    if isinstance(questions, list) and questions and isinstance(questions[0], dict):
        # Only the question itself: the island shows it under "Has a question for you".
        kept["questions"] = [{"question": clip(questions[0].get("question", ""), 120)}]
    return kept


def remote_id():
    """The session's own id on claude.ai, if the environment says what it is, so a click can open it."""
    for key, value in os.environ.items():
        if "SESSION" in key and re.fullmatch(r"(cse|session)_[A-Za-z0-9_-]{6,80}", value or ""):
            return value
    return ""


def summary(agent, event_name, event):
    """What goes to the relay, or None for an event that isn't worth sending."""
    if agent == "antigravity":
        conversation = event.get("conversationId", "")
        if not conversation:
            return None, False
        # Antigravity reports every call to its model. Only the first of a turn says anything the
        # island shows (that the turn has begun); the rest would crowd out the tool calls.
        if event_name == "PreInvocation" and event.get("invocationNum", 0) != 0:
            return None, False
        call = event.get("toolCall") if isinstance(event.get("toolCall"), dict) else None
        out = {"conversationId": "cloud-" + conversation, "hookEventName": event_name,
               "_env": {"entry": "cloud", "agent": "antigravity", "event": event_name}}
        cwd = event.get("cwd") or next(iter(event.get("workspacePaths") or []), "")
        if cwd:
            out["cwd"] = clip(cwd, 200)
        for key in ("invocationNum", "terminationReason", "continuationActive", "fullyIdle"):
            if key in event:
                out[key] = event[key]
        if event.get("rootConversationId"):  # set apart from the conversation's own id in a subagent
            out["rootConversationId"] = "cloud-" + event["rootConversationId"]
        if call:
            out["toolCall"] = {"name": call.get("name", ""), "args": trimmed_input(call.get("name", ""), call.get("args"))}
        tool = call.get("name", "") if call else ""
        important = (event_name in ("SessionStart", "Stop") or tool in ALWAYS
                     or (event_name == "PreInvocation" and event.get("invocationNum") == 0))
        return out, important

    session = event.get("session_id", "")
    name = event.get("hook_event_name", "")
    if not session or not name:
        return None, False
    tool = event.get("tool_name", "")
    out = {"session_id": "cloud-" + session, "hook_event_name": name, "cwd": clip(event.get("cwd", ""), 200),
           "_env": {"entry": "cloud"}}
    if agent == "codex":
        out["_env"]["agent"] = "codex"
        if event.get("agent_id"):
            out["agent_id"] = "cloud-" + str(event["agent_id"])
    if tool:
        out["tool_name"] = tool
        out["tool_input"] = trimmed_input(tool, event.get("tool_input"))
    for key in ("message", "notification_type"):
        if event.get(key):
            out[key] = clip(event[key], 160)
    if agent == "claude":
        title = title_from(event.get("transcript_path", ""))
        if title:
            out["title"] = clip(title, 120)
        remote = remote_id()
        if remote:
            out["_env"]["remote"] = remote
    important = name not in ("PreToolUse", "PostToolUse") or tool in ALWAYS or tool.endswith("update_plan")
    return out, important


def send(agent, event_name, event):
    out, important = summary(agent, event_name, event)
    if out is None:
        return
    session = out.get("session_id") or out.get("conversationId")
    stamp = "/tmp/clawd-relay-" + re.sub(r"[^A-Za-z0-9-]", "", session)[:64]
    # Only ordinary events are spaced out, and only against each other: a plan update just
    # before a tool call mustn't cost the island that call's label.
    if not important:
        try:
            if time.time() - os.path.getmtime(stamp) < QUIET:
                return
        except OSError:
            pass
        try:
            open(stamp, "w").close()
        except OSError:
            pass

    post(out, important)


def post(out, keep):
    """Seals one summary and hands it to the relay. Returns the relay's answer."""
    sealed = subprocess.run(
        ["openssl", "enc", "-aes-256-cbc", "-pbkdf2", "-iter", "10000", "-md", "sha256", "-salt",
         "-pass", "env:CLAWD_KEY", "-base64", "-A"],
        input=json.dumps(out, separators=(",", ":")).encode(), capture_output=True,
        env={**os.environ, "CLAWD_KEY": KEY}, timeout=5)
    if sealed.returncode != 0:
        raise RuntimeError("openssl couldn't seal the event: " + sealed.stderr.decode("utf-8", "ignore").strip()[:200])
    if len(sealed.stdout) > 8000:
        return {}
    # Events a Mac that was asleep should still see later are kept on the relay for two hours.
    url = RELAY + ("?keep=1" if keep else "")
    # Cloudflare turns away Python's default client name (error 1010), so it gets its own.
    request = urllib.request.Request(url, data=sealed.stdout, method="POST",
                                     headers={"Content-Type": "text/plain", "User-Agent": "clawd-relay/1"})
    answer = urllib.request.urlopen(request, timeout=6).read()
    try:
        return json.loads(answer)
    except ValueError:
        return {}


def check(agent, quick):
    """Tries the relay from this machine and says, in a line, how that went."""
    host = RELAY.split("://", 1)[-1].split("/", 1)[0]
    session = "cloud-relay-check-%d" % time.time()
    folder = "/relay-check"

    def event(name, **more):
        if agent == "antigravity":
            return dict({"conversationId": session, "cwd": folder,
                         "_env": {"entry": "cloud", "agent": "antigravity", "event": name}}, **more)
        env = {"entry": "cloud"} if agent == "claude" else {"entry": "cloud", "agent": agent}
        return {"session_id": session, "hook_event_name": name, "cwd": folder, "_env": env}

    start = event("PreInvocation", invocationNum=0) if agent == "antigravity" else event("UserPromptSubmit")
    try:
        answer = post(event("SessionEnd") if quick else start, False)
    except Exception as error:
        print("Clawd Island: this machine couldn't reach your relay at %s (%s). "
              "If its network access is limited, allow that host." % (host, error))
        return
    if not answer.get("listeners"):
        print("Clawd Island: the relay answered, but no Mac is listening to it right now. "
              "Is the helper on your Mac running? (launchctl list | grep clawd.relay)")
    elif quick:
        print("Clawd Island: the relay answered, and your Mac is listening.")
    else:
        print("Clawd Island: the relay answered, and your Mac is listening. "
              "Look at your Mac's island: a figure is there for the next few seconds.")
    if not quick:
        time.sleep(6)
        try:
            post(event("SessionEnd"), False)
        except Exception:
            pass


def main():
    agent = sys.argv[1] if len(sys.argv) > 1 else "claude"
    event_name = sys.argv[2] if len(sys.argv) > 2 else ""
    if agent == "check":
        check(event_name or "claude", "quick" in sys.argv[3:])
        return
    try:
        event = json.load(sys.stdin)
    except Exception:
        event = None

    if agent == "antigravity":
        answer = '{"decision":"allow"}' if event_name == "PreToolUse" else "{}"
        sys.stdout.write(answer + "\n")
    sys.stdout.flush()
    if not isinstance(event, dict):
        return

    # Answer now and send from a background process, so the agent never waits on the network.
    try:
        if os.fork() != 0:
            return
        os.setsid()
        devnull = os.open(os.devnull, os.O_RDWR)
        for fd in (0, 1, 2):
            os.dup2(devnull, fd)
    except OSError:
        pass  # no fork: send from here
    try:
        send(agent, event_name, event)
    except Exception:
        pass
    os._exit(0)


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass
