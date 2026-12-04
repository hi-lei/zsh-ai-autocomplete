#!/usr/bin/env python3
"""Line-editor tests: real keys into a real zsh. Run with: python3 test/zle_test.py [name-part ...]"""

import json
import os
import sys
import time
import traceback

from zle_driver import Shell

TAB, ENTER, ESC, CTRL_G, CTRL_J, CTRL_U = "\t", "\r", "\x1b", "\x07", "\n", "\x15"
CTRL_ENTER = "\x1b[13;5u"
RIGHT = "\x1b[C"
PREVIEW = "<nl>  ⤷ "
TESTS = []
# The plugins this one must live beside. A test that needs one is skipped when it is not installed.
AUTOSUGGESTIONS = os.environ.get(
    "ZAC_TEST_AUTOSUGGESTIONS", "/opt/homebrew/share/zsh-autosuggestions/zsh-autosuggestions.zsh"
)
HIGHLIGHTING = os.environ.get(
    "ZAC_TEST_HIGHLIGHTING", "/opt/homebrew/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh"
)


POWERLEVEL10K = os.environ.get("ZAC_TEST_POWERLEVEL10K", os.path.expanduser("~/powerlevel10k/powerlevel10k.zsh-theme"))


class Skip(Exception):
    pass


def need(*paths):
    for path in paths:
        if not os.path.exists(path):
            raise Skip(f"{path} is not installed")


def test(function):
    TESTS.append(function)
    return function


def equal(actual, expected, what):
    assert actual == expected, f"{what}: expected {expected!r}, got {actual!r}"


@test
def tab_on_a_request_shows_a_grey_preview_and_leaves_the_line():
    shell = Shell()
    try:
        shell.answer("kubectl --context west-prod get pods")
        shell.keys("# pods in prod")
        dump = shell.dump()
        equal((dump["state"], dump["post"]), ("idle", ""), "typing alone")
        equal(shell.calls(), 0, "model calls before Tab")
        shell.keys(TAB)
        dump = shell.until("preview")
        equal(dump["buffer"], "# pods in prod", "the typed line")
        equal(dump["post"], PREVIEW + "kubectl --context west-prod get pods", "the preview")
        equal(dump["verdict"], "run", "verdict")
        assert dump["highlight"].endswith(" fg=8 memo=zsh-ai-autocomplete"), dump["highlight"]
        equal(shell.calls(), 1, "model calls")
        assert "Request: pods in prod" in shell.sent(), shell.sent()
    finally:
        shell.close()


@test
def a_draft_before_the_hash_is_sent_as_the_draft():
    shell = Shell()
    try:
        shell.answer("kubectl --context west-prod logs svc/checkout")
        shell.keys("kubectl --context # use west prod and show checkout logs" + TAB)
        dump = shell.until("preview")
        equal(dump["buffer"], "kubectl --context # use west prod and show checkout logs", "the typed line")
        sent = shell.sent()
        assert "Draft: kubectl --context\n" in sent and "Request: use west prod and show checkout logs" in sent, sent
    finally:
        shell.close()


@test
def enter_on_a_request_only_line_confirms_the_suggestion():
    shell = Shell()
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "cat seen.txt", "the suggestion ran")
        assert b"hello" in shell.output, "its output"
        shell.answer("rm -rf build")
        (shell.home / "build").mkdir()
        shell.keys("# clean the build" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        equal(shell.until("idle")["buffer"], "# rm -rf build   # not run: rm is not on the read-only list", "a held suggestion lands in the line")
        shell.keys(ENTER)
        shell.dump()
        assert (shell.home / "build").exists(), "a held command ran"
        equal(len(shell.rows("commands.tsv")), 1, "nothing else ran")
    finally:
        shell.close()


@test
def enter_beside_a_draft_runs_the_draft_not_the_suggestion():
    shell = Shell()
    try:
        shell.answer("touch should-not-exist")
        shell.keys("true # make a file" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "true", "the draft ran")
        assert not (shell.home / "should-not-exist").exists(), "the suggestion ran on Enter"
    finally:
        shell.close()


@test
def enter_can_be_kept_for_the_typed_line_only():
    shell = Shell(before="ZAC_ENTER=line")
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        dump = shell.until("idle")
        equal((dump["buffer"], dump["post"]), ("", ""), "after Enter")
        equal(shell.rows("commands.tsv"), [], "nothing ran")
    finally:
        shell.close()


@test
def confirm_runs_a_read_only_suggestion():
    shell = Shell()
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        rows = shell.wait_rows("commands.tsv", 1)
        equal(rows[0][1:], ["0", "0", str(shell.home.resolve()), "cat seen.txt"], "the recorded run")
        equal(shell.wait_rows("pairs.tsv", 1)[0][1:], ["good", "show the file", "cat seen.txt"], "the pair")
        dump = shell.until("idle")
        equal((dump["buffer"], dump["post"]), ("", ""), "the next prompt")
        assert b"hello" in shell.output, "the command's output"
    finally:
        shell.close()


@test
def confirm_holds_a_command_that_changes_state():
    shell = Shell()
    try:
        shell.answer("rm -rf build", risk="write")
        shell.keys("# clean the build" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "hold", "verdict")
        equal(dump["post"], PREVIEW + "rm -rf build   will not run: rm is not on the read-only list", "the preview")
        (shell.home / "build").mkdir()
        shell.keys(CTRL_J)
        dump = shell.until("idle")
        equal(dump["buffer"], "# rm -rf build   # not run: rm is not on the read-only list", "the line after confirming")
        equal(dump["post"], "", "the preview is gone")
        shell.keys(ENTER)
        shell.dump()
        assert (shell.home / "build").exists(), "a held command ran"
        equal(shell.rows("commands.tsv"), [], "nothing ran")
    finally:
        shell.close()


@test
def a_read_only_command_the_model_calls_risky_is_held():
    shell = Shell()
    try:
        shell.answer("ls", risk="write")
        shell.keys("# list" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "hold", "verdict")
        assert "the model marks it as changing something" in dump["post"], dump["post"]
    finally:
        shell.close()


@test
def the_model_cannot_make_a_risky_command_run():
    shell = Shell()
    try:
        shell.answer("touch made-by-model", risk="read")
        shell.keys("# make a file" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "hold", "verdict")
        shell.keys(CTRL_ENTER)
        shell.until("idle")
        assert not (shell.home / "made-by-model").exists(), "a command off the read-only list ran"
    finally:
        shell.close()


@test
def a_placeholder_holds_the_command():
    shell = Shell()
    try:
        shell.answer("kubectl -n <k8s.namespace> get pods")
        shell.keys("# pods" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "hold", "verdict")
        assert "has a placeholder to fill in" in dump["post"], dump["post"]
    finally:
        shell.close()


@test
def by_default_nothing_runs_on_confirm():
    shell = Shell(after="unset ZAC_RUN")
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "accept", "verdict")
        equal(dump["post"], PREVIEW + "cat seen.txt", "the preview")
        shell.keys(CTRL_ENTER)
        dump = shell.until("idle")
        equal(dump["buffer"], "cat seen.txt", "the suggestion is in the line as an ordinary command")
        equal(shell.rows("commands.tsv"), [], "nothing has run")
        shell.keys(ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "cat seen.txt", "the user's own Enter runs it")
        equal(shell.wait_rows("pairs.tsv", 1)[0][1:], ["good", "show the file", "cat seen.txt"], "and it is remembered")
        (shell.home / "build").mkdir()
        shell.answer("rm -rf build")
        shell.keys("# clean" + TAB)
        equal(shell.until("preview")["verdict"], "hold", "a risky suggestion")
        shell.keys(ENTER)
        equal(shell.until("idle")["buffer"], "# rm -rf build   # not run: rm is not on the read-only list", "is still commented out")
    finally:
        shell.close()


@test
def a_confirm_key_pressed_before_the_suggestion_could_be_seen_is_ignored():
    shell = Shell(after="ZAC_MIN_PREVIEW_MS=1500\nunset ZAC_RUN")
    try:
        shell.answer("ls -la")
        shell.keys("# list files" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        dump = shell.dump()
        equal((dump["state"], dump["buffer"]), ("preview", "# list files"), "Enter too soon does nothing")
        shell.keys(CTRL_J)
        equal(shell.dump()["state"], "preview", "nor does the confirm key")
        equal(shell.rows("commands.tsv"), [], "nothing ran")
        time.sleep(1.6)
        shell.keys(ENTER)
        equal(shell.until("idle")["buffer"], "ls -la", "once it has been on screen, Enter confirms")
    finally:
        shell.close()


@test
def read_only_mode_is_an_opt_in():
    shell = Shell(after="ZAC_RUN=read-only")
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        equal(shell.until("preview")["verdict"], "run", "verdict")
        shell.keys(CTRL_ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "cat seen.txt", "confirm runs it")
    finally:
        shell.close()


@test
def escape_and_ctrl_g_dismiss_and_typing_dismisses():
    shell = Shell()
    try:
        shell.answer("ls")
        for key in (ESC, CTRL_G):
            shell.keys(CTRL_U + "# list" + TAB)
            shell.until("preview")
            shell.keys(key)
            time.sleep(0.6)  # a lone Esc is only read once zsh's key timeout has passed
            dump = shell.until("idle")
            equal((dump["buffer"], dump["post"]), ("# list", ""), f"after {key!r}")
        shell.keys(CTRL_U + "# list" + TAB)
        shell.until("preview")
        shell.keys("x")
        dump = shell.until("idle")
        equal((dump["buffer"], dump["post"]), ("# listx", ""), "after typing")
    finally:
        shell.close()


@test
def tab_again_asks_for_a_different_answer():
    shell = Shell()
    try:
        shell.answer("ls -la")
        shell.keys("# list files" + TAB)
        shell.until("preview")
        shell.answer("ls -lah")
        shell.keys(TAB)
        deadline = time.time() + 5
        while shell.calls() < 2 and time.time() < deadline:
            time.sleep(0.05)
        dump = shell.until("preview")
        equal(dump["post"], PREVIEW + "ls -lah", "the second preview")
        assert "Do not answer with any of these again:\n- ls -la\n" in shell.sent(), shell.sent()
    finally:
        shell.close()


@test
def tab_elsewhere_is_still_completion():
    shell = Shell()
    try:
        (shell.home / "only-one-file.txt").write_text("")
        shell.keys("ls only-o" + TAB)
        time.sleep(0.3)
        dump = shell.dump()
        equal(dump["buffer"], "ls only-one-file.txt ", "completion result")
        equal(shell.calls(), 0, "model calls")
        shell.keys(CTRL_U + "## a note" + TAB)
        time.sleep(0.2)
        equal(shell.dump()["state"], "idle", "a double hash is not a request")
        equal(shell.calls(), 0, "model calls for a note")
    finally:
        shell.close()


@test
def a_failed_ask_says_why_and_tab_retries():
    shell = Shell()
    try:
        shell.set_fake(exit=28)
        shell.keys("# list" + TAB)
        dump = shell.until("message")
        equal(dump["post"], "<nl>  ✗ no answer within 6 s", "the reason")
        equal(dump["buffer"], "# list", "the typed line")
        shell.answer("ls")
        shell.keys(TAB)
        equal(shell.until("preview")["post"], PREVIEW + "ls", "after a retry")
        shell.keys(CTRL_U)
        shell.set_fake(status=401, response='{"error":{"message":"bad key"}}')
        shell.keys("# list" + TAB)
        equal(shell.until("message")["post"], "<nl>  ✗ the model service answered 401: bad key", "http error")
        shell.keys(CTRL_ENTER)
        dump = shell.until("idle")
        equal(dump["buffer"], "", "confirm with no suggestion acts as Enter")
    finally:
        shell.close()


@test
def no_key_is_reported_without_a_call():
    shell = Shell(after="ZAC_API_KEY=")
    try:
        shell.keys("# list" + TAB)
        dump = shell.until("message")
        assert "no API key" in dump["post"], dump["post"]
        equal(shell.calls(), 0, "model calls")
    finally:
        shell.close()


@test
def typing_while_waiting_drops_the_answer():
    shell = Shell()
    try:
        shell.answer("ls")
        (shell.fake / "delay").write_text("1")
        shell.keys("# list" + TAB)
        equal(shell.until("asking")["post"], "<nl>  … asking", "while waiting")
        shell.keys(" more")
        dump = shell.until("idle")
        equal((dump["buffer"], dump["post"]), ("# list more", ""), "after typing on")
        time.sleep(1.4)
        dump = shell.dump()
        equal((dump["state"], dump["post"]), ("idle", ""), "the late answer")
    finally:
        shell.close()


@test
def a_lone_hash_fixes_the_last_failed_command():
    shell = Shell()
    try:
        shell.keys("ls /no/such/folder-here" + ENTER)
        shell.wait_rows("commands.tsv", 1)
        equal(shell.dump()["last"].rsplit("|", 1)[0], "ls /no/such/folder-here", "the last command")
        assert shell.dump()["last"].rsplit("|", 1)[1] != "0", "its exit status"
        shell.answer("ls /tmp")
        shell.keys("#" + TAB)
        dump = shell.until("preview")
        equal(dump["post"], PREVIEW + "ls /tmp", "the fix")
        assert "The last command failed.\nCommand: ls /no/such/folder-here\nExit status: " in shell.sent(), shell.sent()
        shell.keys(CTRL_U + "true" + ENTER)
        shell.wait_rows("commands.tsv", 2)
        shell.keys("#" + TAB)
        equal(shell.until("message")["post"], "<nl>  ✗ the last command did not fail", "after a success")
    finally:
        shell.close()


@test
def a_mistyped_command_is_fixed_without_the_model():
    shell = Shell(before="mygreatcmd() { print ran-it }")
    try:
        shell.keys("mygreatcdm" + ENTER)
        shell.wait_rows("commands.tsv", 1)
        shell.keys("#" + TAB)
        dump = shell.until("preview")
        assert dump["post"].startswith(PREVIEW + "mygreatcmd"), dump["post"]
        equal(shell.calls(), 0, "model calls")
    finally:
        shell.close()


@test
def commands_feed_templates_values_and_the_next_request():
    shell = Shell(before="kubectl() { return 0 }\nalias k=kubectl")
    try:
        shell.keys("k --context west-prod -n shop logs svc/checkout --since=1h" + ENTER)
        shell.wait_rows("values.tsv", 3)
        equal(
            shell.rows("templates.tsv")[0][1],
            "kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service} --since={kubectl:--since}",
            "the template",
        )
        shell.keys(" kubectl --context hidden get pods" + ENTER)
        shell.keys("kubectl --token abc123 get pods" + ENTER)
        rows = shell.wait_rows("commands.tsv", 2)
        equal(rows[1][4], "kubectl --token <token> get pods", "the secret is redacted")
        assert "hidden" not in (shell.data / "commands.tsv").read_text(), "a line with a leading space was stored"
        shell.answer("kubectl --context west-prod -n shop logs svc/checkout | grep -i error")
        shell.keys("# west prod checkout error logs" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "run", "verdict")
        sent = shell.sent()
        assert "k8s.context: west-prod (seen with k8s.namespace=shop,k8s.service=checkout)" in sent, sent
        assert "- kubectl --context {k8s.context} -n {k8s.namespace} logs svc/{k8s.service}" in sent, sent
        assert "abc123" not in sent, "a secret was sent"
    finally:
        shell.close()


@test
def a_failed_suggestion_and_its_correction_are_remembered():
    shell = Shell(before="kubectl() { [[ $2 != bad ]] }")
    try:
        shell.answer("kubectl get bad")
        shell.keys("# list things" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        equal(shell.wait_rows("pairs.tsv", 1)[0][1:], ["bad", "list things", "kubectl get bad"], "the failure")
        shell.keys("kubectl get good" + ENTER)
        equal(shell.wait_rows("pairs.tsv", 2)[1][1:], ["good", "list things", "kubectl get good"], "the correction")
        shell.answer("kubectl get good")
        shell.keys("# list things" + TAB)
        shell.until("preview")
        sent = shell.sent()
        assert "do not repeat them:\n- kubectl get bad\n" in sent, sent
        assert '"list things" -> kubectl get good' in sent, sent
    finally:
        shell.close()


@test
def a_plugin_that_takes_tab_later_is_wrapped_at_the_next_prompt():
    after = "late-complete() { LBUFFER+=LATE }\nzle -N late-complete\nbindkey '^I' late-complete"
    shell = Shell(after=after)
    try:
        assert shell.dump()["tab"].endswith(" _zac_tab"), shell.dump()["tab"]
        shell.keys("ls " + TAB)
        time.sleep(0.2)
        equal(shell.dump()["buffer"], "ls LATE", "the other plugin's Tab still works")
        shell.answer("ls")
        shell.keys(CTRL_U + "# list" + TAB)
        equal(shell.until("preview")["post"], PREVIEW + "ls", "requests still work")
    finally:
        shell.close()


@test
def default_keys_can_be_left_alone():
    shell = Shell(before="ZAC_NO_DEFAULT_KEYS=1", after="bindkey '^T' zac-ask")
    try:
        assert not shell.dump()["tab"].endswith(" _zac_tab"), shell.dump()["tab"]
        shell.answer("ls")
        shell.keys("# list" + "\x14")
        equal(shell.until("preview")["post"], PREVIEW + "ls", "the user's own key")
    finally:
        shell.close()


@test
def the_preview_names_the_key_that_confirms():
    shell = Shell(after="unset ZAC_CONFIRM_HINT")
    try:
        shell.answer("ls -la")
        shell.keys("# list files" + TAB)
        equal(shell.until("preview")["post"], PREVIEW + "ls -la   [Ctrl + Enter]", "a request-only line")
        shell.answer("rm -rf build")
        shell.keys(CTRL_U + "# clean" + TAB)
        equal(
            shell.until("preview")["post"],
            PREVIEW + "rm -rf build   [Ctrl + Enter to edit]  will not run: rm is not on the read-only list",
            "a held suggestion",
        )
        shell.answer("cat <file>")
        shell.keys(CTRL_U + "# show a file" + TAB)
        equal(shell.until("preview")["post"], PREVIEW + "cat <file>   [Ctrl + Enter to fill in]", "something to fill in")
        shell.answer("ssh <host> uptime")
        shell.keys(CTRL_U + "# uptime of a server" + TAB)
        equal(
            shell.until("preview")["post"],
            PREVIEW + "ssh <host> uptime   [Ctrl + Enter to edit]  will not run: ssh is not on the read-only list",
            "something to fill in that is not read-only either",
        )
        shell.answer("ls -la")
        shell.keys(CTRL_U + "true # list files" + TAB)
        equal(shell.until("preview")["post"], PREVIEW + "ls -la   [Ctrl + J]", "beside a draft")
        explained = b"Enter ran your own line, not the suggestion. Confirm a suggestion with Ctrl + J"
        shell.keys(ENTER)
        shell.wait_rows("commands.tsv", 1)
        shell.until("idle")
        equal(shell.output.count(explained), 1, "Enter beside a draft is explained")
        shell.keys("true # list files" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        shell.wait_rows("commands.tsv", 2)
        shell.until("idle")
        equal(shell.output.count(explained), 1, "and only once")
    finally:
        shell.close()


@test
def a_kubernetes_request_is_sent_with_the_local_context_names():
    shell = Shell()
    try:
        shell.answer("kubectl --context fixture-west-prod get ns")
        shell.keys("# find west prod ns" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "run", "verdict")
        sent = shell.sent()
        assert "- fixture-west-prod\n- fixture-west-prod-fqdn\n- platform-west-prod\n- fixture-west-staging (current)\n" in sent, sent
        calls = (shell.fake / "kubectl-calls").read_text().splitlines()
        equal(sorted(set(calls)), ["config current-context", "config get-contexts -o name"], "kubectl calls")
    finally:
        shell.close()


@test
def the_scan_is_suggested_once_and_runs_on_request():
    shell = Shell()
    try:
        notice = b"zsh-ai-autocomplete: run zac scan once"
        equal(shell.output.count(notice), 1, "the notice at the first prompt")
        shell.keys(" print -s 'kubectl --context hist-ctx -n hist-ns get pods'; print -s 'ssh hist-host'" + ENTER)
        shell.keys(" print -s 'mytool --cfg ghp_abcdefghijklmnopqrstuvwx012345 run'" + ENTER)
        history = shell.home / "history-for-scan"
        shell.keys(f" fc -W {history}" + ENTER)
        shell.keys(f" zac scan --history {history} --lines 50" + ENTER)
        deadline = time.time() + 8
        while b"Build the plugin's own cleaned copy" not in shell.output:
            assert time.time() < deadline, bytes(shell.output[-600:])
            time.sleep(0.05)
        assert b"1 lines hold what looks like a secret" in shell.output, bytes(shell.output[-800:])
        assert b"ghp_abcdefghijklmnopqrstuvwx012345" not in shell.output.split(b"zac scan: ")[-1], "the report shows a secret"
        equal(shell.rows("values.tsv"), [], "nothing is stored before the answer")
        shell.keys("y" + ENTER)
        rows = shell.wait_rows("values.tsv", 3)
        equal(sorted((row[1], row[2]) for row in rows), [("k8s.context", "hist-ctx"), ("k8s.namespace", "hist-ns"), ("ssh.host", "hist-host")], "learned values")
        equal(shell.wait_rows("secret-flags.tsv", 1), [["mytool", "--cfg", "<secret>"]], "the learned place")
        shell.keys("mytool --cfg plainword run" + ENTER)
        deadline = time.time() + 5
        while not any(row[4] == "mytool --cfg <secret> run" for row in shell.rows("commands.tsv")):
            assert time.time() < deadline, shell.rows("commands.tsv")[-3:]
            time.sleep(0.05)
        assert "plainword" not in (shell.data / "commands.tsv").read_text(), "a value at a learned place was stored"
    finally:
        shell.close()
    again = Shell()
    try:
        again.dump()
    finally:
        again.close()


@test
def a_suggestion_with_a_placeholder_goes_in_the_line_as_an_ordinary_command():
    shell = Shell()
    try:
        shell.answer('curl -H "Authorization: Bearer <token>" https://api.example.test/v1/models')
        shell.keys("# list the models from the api" + TAB)
        dump = shell.until("preview")
        equal(dump["verdict"], "hold", "verdict")
        assert dump["post"].endswith("   has a placeholder to fill in"), dump["post"]
        shell.keys(CTRL_ENTER)
        dump = shell.until("idle")
        equal(
            dump["buffer"],
            'curl -H "Authorization: Bearer <token>" https://api.example.test/v1/models'
            "   # fill in <token>; better: use an environment variable",
            "the line has no comment sign in front",
        )
        equal(dump["cursor"], str(len('curl -H "Authorization: Bearer ')), "the cursor is on the placeholder")
        equal(dump["selected"], "<token>", "the placeholder is selected")
    finally:
        shell.close()


@test
def enter_runs_a_line_with_a_placeholder_as_it_is():
    shell = Shell()
    try:
        shell.answer("echo <token> done")
        shell.keys("# say it" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        equal(shell.until("idle")["buffer"], 'echo "<token>" done   # fill in <token>; better: use an environment variable', "the line")
        shell.keys(ENTER)
        row = shell.wait_rows("commands.tsv", 1)[0]
        equal(row[4], 'echo "<token>" done', "the line ran as it stood")
        assert b"<token> done" in shell.output.split(b"fill in <token>")[-1], "the placeholder was plain text to the shell"
        dump = shell.dump()
        equal((dump["state"], dump["post"]), ("idle", ""), "the plugin says nothing")
    finally:
        shell.close()


@test
def the_confirm_key_moves_between_placeholders_and_typing_replaces_them():
    for jump_key in (CTRL_J, CTRL_ENTER):
        shell = Shell()
        try:
            shell.answer("echo <first> and <second>")
            shell.keys("# two things" + TAB)
            shell.until("preview")
            shell.keys(CTRL_ENTER)
            dump = shell.until("idle")
            equal(dump["buffer"], 'echo "<first>" and "<second>"   # fill in <first>, <second>', "the line")
            equal((dump["cursor"], dump["selected"]), ("6", "<first>"), "the first placeholder is selected")
            shell.keys(jump_key)
            dump = shell.dump()
            equal((dump["cursor"], dump["selected"]), (str(len('echo "<first>" and "')), "<second>"), "the key moves to the next")
            shell.keys(jump_key)
            equal(shell.dump()["selected"], "<first>", "and wraps to the first")
            shell.keys("one")
            dump = shell.dump()
            equal(dump["buffer"], 'echo "one" and "<second>"   # fill in <first>, <second>', "typing replaces the selected placeholder")
            equal(shell.rows("commands.tsv"), [], "nothing has run")
            shell.keys(jump_key)
            equal(shell.dump()["selected"], "<second>", "the key moves to the one that is left")
            shell.keys("two")
            equal(shell.dump()["buffer"], 'echo "one" and "two"   # fill in <first>, <second>', "the second is replaced")
            shell.keys(jump_key)
            equal(shell.wait_rows("commands.tsv", 1)[0][4], 'echo "one" and "two"', "with nothing left to fill in, the key runs the line")
            assert b"one and two" in shell.output, "its output"
        finally:
            shell.close()


@test
def moving_away_from_a_selected_placeholder_keeps_it():
    shell = Shell()
    try:
        shell.answer("echo <first> end")
        shell.keys("# one thing" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        shell.until("idle")
        shell.keys("\x05")  # Ctrl-E, end of line
        equal(shell.dump()["selected"], "", "moving away deselects")
        shell.keys("x")
        assert shell.dump()["buffer"].startswith('echo "<first>" end'), "typing elsewhere does not touch the placeholder"
    finally:
        shell.close()


@test
def a_risky_command_with_a_placeholder_is_commented_out_too():
    for answer, line in (
        ("rm -rf <dir>", "# rm -rf <dir>   # not run: rm is not on the read-only list; fill in <dir>"),
        ("rm -rf work  #<a>", "# rm -rf work   # not run: rm is not on the read-only list"),
    ):
        shell = Shell()
        try:
            (shell.home / "work").mkdir()
            shell.answer(answer)
            shell.keys("# clean up" + TAB)
            dump = shell.until("preview")
            assert "will not run: rm is not on the read-only list" in dump["post"], dump["post"]
            shell.keys(ENTER)
            dump = shell.until("idle")
            equal(dump["buffer"], line, "the line is commented out")
            equal(dump["selected"], "", "no placeholder is selected in a comment")
            shell.keys(ENTER + ENTER)
            shell.dump()
            assert (shell.home / "work").exists(), "pressing Enter again ran it"
            equal(shell.rows("commands.tsv"), [], "nothing ran")
        finally:
            shell.close()


@test
def a_placeholder_that_cannot_be_quoted_lands_commented_out():
    shell = Shell()
    try:
        (shell.home / "Makefile").write_text("anything\n")
        (shell.home / "notes.txt").write_text("keep\n")
        shell.answer('cat ""<Makefile> notes.txt')
        shell.keys("# show a file and my notes" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        buffer = shell.until("idle")["buffer"]
        assert buffer.startswith('# cat ""<Makefile> notes.txt'), buffer
        shell.keys(ENTER)
        shell.dump()
        equal((shell.home / "notes.txt").read_text(), "keep\n", "Enter on the held line did not overwrite the next word")
    finally:
        shell.close()


@test
def an_unfilled_placeholder_cannot_act_as_a_redirection():
    shell = Shell()
    try:
        (shell.home / "file").write_text("anything\n")
        (shell.home / "notes.txt").write_text("keep\n")
        shell.answer("cat <file> notes.txt")
        shell.keys("# show a file and my notes" + TAB)
        shell.until("preview")
        shell.keys(CTRL_ENTER)
        equal(shell.until("idle")["buffer"], 'cat "<file>" notes.txt   # fill in <file>', "the placeholder is quoted in the line")
        shell.keys(ENTER)
        shell.wait_rows("commands.tsv", 1)
        equal((shell.home / "notes.txt").read_text(), "keep\n", "running it unfilled did not overwrite the next word")
    finally:
        shell.close()


@test
def the_models_own_warning_holds_a_command_that_only_had_a_placeholder():
    shell = Shell()
    try:
        shell.answer("cat <file>", risk="write")
        shell.keys("# show a file" + TAB)
        dump = shell.until("preview")
        assert "the model marks it as changing something" in dump["post"], dump["post"]
        shell.keys(CTRL_ENTER)
        assert shell.until("idle")["buffer"].startswith("# cat <file>   # not run: the model marks it"), "it is commented out"
    finally:
        shell.close()


@test
def a_narrow_terminal_keeps_the_reason_a_command_will_not_run():
    shell = Shell(env={"COLUMNS": "80"})
    try:
        shell.answer("rm -rf " + "x" * 100)
        shell.keys("# long and risky" + TAB)
        post = shell.until("preview")["post"]
        assert len(post) - len("<nl>") <= 80, post
        assert post.endswith("will not run: rm is not on the read-only list"), post
    finally:
        shell.close()


@test
def comments_stay_comments_even_if_the_option_is_turned_off():
    shell = Shell(after="unsetopt interactive_comments")
    try:
        (shell.home / "build").mkdir()
        shell.answer("rm -rf build ; touch made-anyway")
        shell.keys("# clean" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        assert shell.until("idle")["buffer"].startswith("# rm -rf build ; touch made-anyway"), "the held line"
        shell.keys(ENTER)
        shell.dump()
        assert (shell.home / "build").exists() and not (shell.home / "made-anyway").exists(), "part of a held line ran"
    finally:
        shell.close()


@test
def a_risky_command_without_a_placeholder_stays_commented_out():
    shell = Shell()
    try:
        (shell.home / "build").mkdir()
        shell.answer("rm -rf build")
        shell.keys("# clean" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        equal(shell.until("idle")["buffer"], "# rm -rf build   # not run: rm is not on the read-only list", "the line")
        shell.keys(ENTER + ENTER)
        shell.dump()
        assert (shell.home / "build").exists(), "pressing Enter again ran it"
    finally:
        shell.close()


@test
def every_request_is_logged_with_what_was_sent_and_what_the_user_did():
    shell = Shell()
    try:
        (shell.home / "seen.txt").write_text("hello\n")
        shell.answer("cat seen.txt")
        shell.keys("# show the file" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        shell.wait_rows("commands.tsv", 1)
        rows = shell.wait_rows("log.tsv", 4)
        equal([row[1] for row in rows], ["request", "verdict", "action", "ran"], "the events")
        equal(len({row[2] for row in rows}), 1, "one request id")
        request = rows[0]
        equal((request[3], request[4], request[6]), ("ask", "test-model", "ok"), "the request row")
        assert "Request: show the file" in request[7] and "cat seen.txt" in request[8], request
        equal((rows[1][3], rows[1][5]), ("run", "cat seen.txt"), "what was shown")
        equal(rows[2][3], "confirm-run", "what the user did")
        equal(rows[3][3], "0", "how it ended")
        assert "REPLACE_ME_TEST_KEY" not in (shell.data / "log.tsv").read_text(), "the key is in the log"
        shell.answer("rm -rf build")
        shell.keys("# clean" + TAB)
        shell.until("preview")
        shell.keys(ESC)
        time.sleep(0.6)
        shell.until("idle")
        rows = shell.wait_rows("log.tsv", 7)
        equal([(row[1], row[3]) for row in rows[4:]], [("request", "ask"), ("verdict", "hold"), ("action", "dismiss")], "a dismissed one")
        shell.keys(CTRL_U + " zac log 1" + ENTER)
        time.sleep(0.5)
        shell.dump()
        assert b"shown: hold (rm is not on the read-only list): rm -rf build" in shell.output and b"you: dismiss" in shell.output, "zac log output"
    finally:
        shell.close()


@test
def the_log_can_be_switched_off():
    shell = Shell(before="ZAC_LOG=0")
    try:
        shell.answer("ls")
        shell.keys("# list" + TAB)
        shell.until("preview")
        shell.keys(ENTER)
        shell.wait_rows("commands.tsv", 1)
        equal(shell.rows("log.tsv"), [], "the log")
    finally:
        shell.close()


@test
def a_long_preview_is_cut_to_the_terminal_width():
    shell = Shell()
    try:
        shell.answer("echo " + "x" * 300)
        shell.keys("# long" + TAB)
        post = shell.until("preview")["post"]
        assert len(post) - len("<nl>") <= 100 and post.endswith("…"), post
        shell.answer("rm -rf " + "x" * 300)
        shell.keys(CTRL_U + "# long and risky" + TAB)
        post = shell.until("preview")["post"]
        assert len(post) - len("<nl>") <= 100, post
        assert post.endswith("…   will not run: rm is not on the read-only list"), post
    finally:
        shell.close()


@test
def plain_ascii_markers_without_utf8():
    shell = Shell(env={"LANG": "C"})
    try:
        shell.answer("ls")
        shell.keys("# list" + TAB)
        equal(shell.until("preview")["post"], "<nl>  > ls", "the preview")
    finally:
        shell.close()


def beside_other_plugins(before, after):
    shell = Shell(before=before, after=after)
    try:
        shell.keys("echo hello-from-history" + ENTER)
        shell.wait_rows("commands.tsv", 1)
        shell.keys("echo h")
        deadline = time.time() + 5
        while shell.dump()["post"] != "ello-from-history":
            assert time.time() < deadline, f"no history suggestion: {shell.dump()!r}"
            time.sleep(0.05)
        shell.keys(RIGHT)
        equal(shell.dump()["buffer"], "echo hello-from-history", "right arrow accepts the history suggestion")
        shell.answer("ls -la")
        shell.keys(CTRL_U + "# list files" + TAB)
        dump = shell.until("preview")
        equal(dump["post"], PREVIEW + "ls -la", "the preview")
        time.sleep(0.5)  # long enough for zsh-autosuggestions' own background answer to land
        dump = shell.dump()
        equal((dump["state"], dump["post"]), ("preview", PREVIEW + "ls -la"), "the preview stays")
        assert dump["highlight"].endswith("memo=zsh-ai-autocomplete"), dump["highlight"]
        shell.keys(CTRL_ENTER)
        equal(shell.wait_rows("commands.tsv", 2)[1][4], "ls -la", "the confirmed command ran")
        shell.keys("echo h")
        deadline = time.time() + 5
        while shell.dump()["post"] != "ello-from-history":
            assert time.time() < deadline, f"history suggestions stopped: {shell.dump()!r}"
            time.sleep(0.05)
    finally:
        shell.close()


@test
def works_when_loaded_after_zsh_autosuggestions():
    need(AUTOSUGGESTIONS)
    beside_other_plugins(before=f"source {AUTOSUGGESTIONS}", after="")


@test
def works_when_loaded_before_zsh_autosuggestions_and_syntax_highlighting():
    need(AUTOSUGGESTIONS, HIGHLIGHTING)
    beside_other_plugins(before="", after=f"source {AUTOSUGGESTIONS}\nsource {HIGHLIGHTING}")


@test
def works_between_syntax_highlighting_and_zsh_autosuggestions():
    need(AUTOSUGGESTIONS, HIGHLIGHTING)
    beside_other_plugins(before=f"source {HIGHLIGHTING}\nsource {AUTOSUGGESTIONS}", after="")


@test
def works_under_powerlevel10k_with_the_other_plugins():
    need(POWERLEVEL10K, AUTOSUGGESTIONS, HIGHLIGHTING)
    before = (
        "POWERLEVEL9K_DISABLE_CONFIGURATION_WIZARD=true\n"
        f"source {AUTOSUGGESTIONS}\nsource {HIGHLIGHTING}\nsource {POWERLEVEL10K}"
    )
    shell = Shell(before=before)
    try:
        shell.answer("ls -la")
        shell.keys("# list files" + TAB)
        dump = shell.until("preview")
        equal(dump["post"], PREVIEW + "ls -la", "the preview")
        assert "⤷".encode() in shell.output and b"ls -la" in shell.output, "the preview was not written to the terminal"
        shell.keys(CTRL_ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "ls -la", "the confirmed command ran")
        dump = shell.until("idle")
        equal((dump["buffer"], dump["post"]), ("", ""), "the next prompt is clean")
    finally:
        shell.close()


@test
def a_plain_zsh_user_can_install_and_use_it():
    """No oh-my-zsh, no plugin manager, no completion setup: a bare startup file plus install.sh."""
    install = ["--base-url", "https://m.example.test/v1", "--model", "installed-model", "--key-command", "print -r -- REPLACE_ME_INSTALLED_KEY"]
    shell = Shell(install=install)
    try:
        rc = (shell.home / ".zshrc").read_text()
        assert "oh-my-zsh" not in rc and "# >>> zsh-ai-autocomplete >>>" in rc, rc
        dump = shell.dump()
        assert dump["tab"].endswith(" _zac_tab"), dump["tab"]
        (shell.home / "seen.txt").write_text("hello\n")
        shell.keys("cat se" + TAB)
        time.sleep(0.3)
        equal(shell.dump()["buffer"], "cat seen.txt ", "Tab still completes a file name")
        shell.answer("cat seen.txt")
        shell.keys(CTRL_U + "# show the file" + TAB)
        equal(shell.until("preview")["post"], PREVIEW + "cat seen.txt   [Ctrl + Enter]", "the preview")
        body = json.loads((shell.fake / "body").read_text())
        equal(body["model"], "installed-model", "the model the installer saved")
        equal((shell.fake / "header").read_text().strip(), "Authorization: Bearer REPLACE_ME_INSTALLED_KEY", "the key")
        shell.keys(ENTER)
        equal(shell.until("idle")["buffer"], "cat seen.txt", "confirming puts it in the line")
        shell.keys(ENTER)
        equal(shell.wait_rows("commands.tsv", 1)[0][4], "cat seen.txt", "Enter runs it")
        shell.keys("# a note left as a comment" + ENTER)
        shell.dump()
        assert b"command not found" not in shell.output, "a comment line was run as a command"
    finally:
        shell.close()


def main():
    wanted = sys.argv[1:]
    failed = 0
    ran = 0
    for function in TESTS:
        if wanted and not any(part in function.__name__ for part in wanted):
            continue
        ran += 1
        try:
            function()
        except Skip as reason:
            ran -= 1
            print(f"SKIP {function.__name__}: {reason}")
        except Exception:
            failed += 1
            print(f"FAIL {function.__name__}")
            traceback.print_exc()
    print(f"zle: {ran - failed} passed, {failed} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
