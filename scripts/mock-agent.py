#!/usr/bin/env python3
"""A pretend Claude Code and Codex, for testing Assort without an account.

Save or link it as "claude" or "codex"; it behaves as whichever it's called.
It opens each file in the inbox and uses its first line as the answer:

  topic: Travel; name: Lisbon flight; confidence: 95

Files that don't say so get no answer. A file called "fault" beside the tool makes it
misbehave: "limit", "garbage", "error", "slow", or "models" (lists none).
Each request is added to a file called "calls" beside the tool.
"""
import json
import os
import re
import sys
import time

folder = os.path.dirname(os.path.abspath(sys.argv[0]))
is_claude = os.path.basename(sys.argv[0]) == "claude"
arguments = sys.argv[1:]


def value(flag):
    return arguments[arguments.index(flag) + 1] if flag in arguments else None


try:
    fault = open(os.path.join(folder, "fault")).read().strip()
except FileNotFoundError:
    fault = ""

# MARK: Listing models

if is_claude and "--input-format" in arguments:
    request = json.loads(sys.stdin.readline())
    efforts = ["low", "medium", "high"]
    models = [] if fault == "models" else [
        {"value": "default", "displayName": "Default"},
        {"value": "opus", "displayName": "Opus 5.6", "supportedEffortLevels": efforts},
        {"value": "sonnet", "displayName": "Sonnet 5.6", "supportedEffortLevels": efforts},
        {"value": "claude-haiku-4-5", "displayName": "Haiku 4.5", "overflow": True}]
    print(json.dumps({"type": "control_response", "response": {"request_id": request["request_id"], "response": {"models": models}}}), flush=True)
    sys.exit()

if not is_claude and arguments == ["app-server"]:
    for line in sys.stdin:  # like the real one, keeps going until it's stopped
        if json.loads(line).get("id") == 2:
            efforts = [{"reasoningEffort": effort} for effort in ["high", "low", "medium"]]
            models = [] if fault == "models" else [
                {"model": "gpt-6.3-astra", "displayName": "GPT-6.3-Astra", "supportedReasoningEfforts": efforts, "isDefault": True},
                {"model": "gpt-6.2-sol", "displayName": "GPT-6.2-Sol", "supportedReasoningEfforts": efforts},
                {"model": "gpt-6.1-terra", "displayName": "GPT-6.1 Terra", "supportedReasoningEfforts": efforts},
                {"model": "secret", "displayName": "Secret", "hidden": True}]
            print(json.dumps({"method": "noise"}), flush=True)
            print(json.dumps({"id": 2, "result": {"data": models}}), flush=True)
    sys.exit()

# MARK: Sorting

request = sys.stdin.read()
seen = {root: sorted(names) for root, _, names in os.walk(".") if names}
with open(os.path.join(folder, "calls"), "a") as calls:
    calls.write(json.dumps({"arguments": arguments, "request": request, "folder": os.getcwd(), "seen": seen}) + "\n")

if fault == "slow":
    time.sleep(60)
if fault == "limit":
    message = "You've hit your usage limit."
    if is_claude:
        print(json.dumps({"type": "result", "is_error": True, "result": message}))
    else:
        print(json.dumps({"type": "turn.failed", "error": {"message": message}}))
    sys.exit(1)
if fault == "error":
    sys.exit("Something broke")

moves = []
for name in sorted(os.listdir("inbox")):
    first = open(os.path.join("inbox", name), errors="replace").readline()
    answer = dict(re.findall(r"(\w+): ([^;\n]*)", first))
    if "topic" in answer:
        moves.append({"id": int(answer.get("id", name.split(" ")[0])), "topic": answer["topic"], "name": answer.get("name", name.split(" ", 1)[1]),
                      "confidence": int(answer.get("confidence", 95)), "reason": "It says so."})
plan = {"moves": moves}
if is_claude:
    print("not json" if fault == "garbage" else json.dumps({"type": "result", "is_error": False, "structured_output": plan}))
else:
    print(json.dumps({"type": "turn.completed"}))
    with open(value("-o"), "w") as answer:
        answer.write("not json" if fault == "garbage" else json.dumps(plan))
