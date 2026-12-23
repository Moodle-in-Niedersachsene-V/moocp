#!/usr/bin/env python3
"""Steps as a test account in a test course, for what moocp cannot do.

Development tool of this repository only (CLAUDE.md, A2 "Testbetrieb";
docs/agents/testing.md). Never part of the app or its skills.

    python3 tool/testkonto.py --bindung <testprofile.json> --profil <id> \
        --kurs <id> --konto STUDENT steps.json

Binding file: the one the debug test mode uses (MOOCP_TESTZUGANG_PROFILE),
maintained by a person. Its entry may name a second file "accounts" with more
accounts (<ROLE>_USERNAME / <ROLE>_PASSWORD). Only this script reads them.

steps.json is a list of objects, each with exactly one action:
    {"goto": "/course/view.php?id=12"}
    {"click": "<selector>"}            plus "deletes": "ZZ ..." to delete
    {"fill": ["<selector>", "<text>"]}
    {"select": ["<selector>", "<label>"]}
    {"check": "<selector>"}
    {"read": "<selector>"}             prints the text
    {"screenshot": "<file.png>"}

Before every action: bound instance, no admin area, the page belongs to the
bound course, and the course short name still starts with "moocp-test".
That only test accounts are enrolled is up to the person who maintains the
binding file; that account and its rights on the test instance are what bounds
a click in the end, the guards here only catch mistakes.

Needs the Python package playwright and an installed Chrome.
"""

import argparse
import json
import re
import sys
from urllib.parse import parse_qs, urlsplit

PREFIX = "moocp-test"
ACTIONS = ("goto", "click", "fill", "select", "check", "read", "screenshot")
DELETION = re.compile(r"delete|remove|lösch|entfern|zurücksetzen|reset", re.I)


class Refused(Exception):
    pass


def address_allowed(url, base):
    """Whether [url] lies on the bound instance [base], outside the admin area."""
    u, b = urlsplit(url), urlsplit(base)
    if (u.scheme, u.netloc) != (b.scheme, b.netloc):
        return False
    root = b.path.rstrip("/")
    if not u.path.startswith(root + "/"):
        return False
    path = u.path[len(root):]
    return ".." not in path and "%" not in path and not path.startswith("/admin/")


def target(base, path):
    """The address of a goto step. A sesskey in it would act without a page."""
    url = path if "://" in path else base.rstrip("/") + "/" + path.lstrip("/")
    if not address_allowed(url, base):
        raise Refused("address outside the bound instance or in the admin area")
    if "sesskey" in parse_qs(urlsplit(url).query):
        raise Refused("goto with sesskey; use a click on the course page")
    return url


def in_course(body_classes, course):
    return f"course-{course}" in body_classes.split()


def binding(path, profile, course):
    with open(path, encoding="utf-8") as f:
        entry = json.load(f).get(profile)
    if not entry:
        raise Refused("no binding for this profile")
    if course not in entry.get("courses", []):
        raise Refused("course is not bound as a test course")
    return entry


def account(files, role):
    values = {}
    for path in files:
        with open(path, encoding="utf-8") as f:
            for line in f:
                key, sep, value = line.rstrip("\r\n").partition("=")
                if sep:
                    values.setdefault(key.strip(), value)
    user, password = values.get(f"{role}_USERNAME"), values.get(f"{role}_PASSWORD")
    if not user or not password:
        raise Refused(f"no account {role} in the account files")
    return user, password


def foreign_course(url, body, course):
    """Whether a request names another course than the bound one."""
    values = parse_qs(urlsplit(url).query)
    try:
        # Moodle's AJAX calls send JSON: [{"methodname": ..., "args": {...}}].
        pending = [json.loads(body or "null")]
    except ValueError:
        pending = []
        for key, more in parse_qs(body).items():
            values.setdefault(key, []).extend(more)
    while pending:
        item = pending.pop()
        if isinstance(item, list):
            pending.extend(item)
        elif isinstance(item, dict):
            for key, value in item.items():
                if key in ("course", "courseid") and not isinstance(value, (dict, list)):
                    values.setdefault(key, []).append(str(value))
                else:
                    pending.append(value)
    named = [v for key in ("course", "courseid") for v in values.get(key, [])]
    if urlsplit(url).path.endswith("/course/view.php"):
        named += values.get("id", [])
    return any(v != str(course) for v in named)


def check_step(step, context):
    """The action of a step. Deleting needs a ZZ object named where the click is."""
    names = [a for a in ACTIONS if a in step]
    if len(names) != 1:
        raise Refused("a step has exactly one action")
    name = names[0]
    if name == "click":
        deletes = step.get("deletes")
        if deletes is not None:
            if not deletes.startswith("ZZ") or deletes not in context:
                raise Refused("only ZZ objects named next to the click are deleted")
    return name


def login(context, base, user, password):
    page = context.new_page()
    try:
        page.goto(target(base, "/login/index.php"))
        page.fill("#username", user)
        page.fill("#password", password)
        page.click("#loginbtn")
        page.wait_for_load_state()
    except Exception:
        # Playwright messages repeat what was typed.
        raise Refused("login failed") from None
    if urlsplit(page.url).path.endswith("/login/index.php"):
        raise Refused("login failed")
    return page


class Run:
    def __init__(self, base, course, page, teacher):
        self.base, self.course, self.page, self.teacher = base, course, page, teacher

    def check_short_name(self):
        """Read with the teacher account: only the course settings name it surely."""
        page = self.teacher
        page.goto(target(self.base, f"/course/edit.php?id={self.course}"))
        field = page.locator("input[name=shortname]")
        if field.count() != 1 or not field.input_value().startswith(PREFIX):
            raise Refused(f"the course short name does not start with {PREFIX}")

    def check_page(self):
        if not address_allowed(self.page.url, self.base):
            raise Refused("page outside the bound instance or in the admin area")
        if not in_course(self.page.get_attribute("body", "class") or "", self.course):
            raise Refused("page does not belong to the bound course")

    def step(self, step):
        self.check_short_name()
        if "goto" not in step:
            self.check_page()
        # The row, card or dialog of the element; a confirmation page has none.
        near = self.page.locator(step["click"]).evaluate(
            "e => (e.closest('tr, li, .card, .modal, [role=dialog]')"
            " || e.closest('[role=main]') || e.parentElement).innerText"
        ) if "click" in step else ""
        name = check_step(step, near)
        value = step[name]
        if name == "goto":
            self.page.goto(target(self.base, value))
        elif name == "click":
            element = self.page.locator(value)
            label = " ".join(
                filter(None, [element.inner_text(), element.get_attribute("aria-label"),
                              element.get_attribute("title"), element.get_attribute("href"),
                              element.get_attribute("value"),
                              element.evaluate("e => e.form ? e.form.action : ''"), self.page.url])
            )
            if DELETION.search(label) and "deletes" not in step:
                raise Refused('this click deletes; name the object in "deletes"')
            element.click()
        elif name == "fill":
            self.page.fill(*value)
        elif name == "select":
            self.page.select_option(value[0], label=value[1])
        elif name == "check":
            self.page.check(value)
        elif name == "read":
            print(self.page.inner_text(value))
        elif name == "screenshot":
            self.page.screenshot(path=value, full_page=True)
        self.page.wait_for_load_state()
        self.check_page()
        print(f"ok {name} {urlsplit(self.page.url).path}")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--bindung", required=True)
    p.add_argument("--profil", required=True)
    p.add_argument("--kurs", required=True, type=int)
    p.add_argument("--konto", default="STUDENT", help="role prefix, e.g. TEACHER")
    p.add_argument("steps")
    a = p.parse_args(argv)
    try:
        entry = binding(a.bindung, a.profil, a.kurs)
        base = entry["address"]
        files = [entry["file"], *filter(None, [entry.get("accounts")])]
        with open(a.steps, encoding="utf-8") as f:
            steps = json.load(f)

        from playwright.sync_api import sync_playwright

        with sync_playwright() as pw:
            browser = pw.chromium.launch(channel="chrome")

            def context():
                c = browser.new_context(locale="de-DE")

                def route(r):
                    request = r.request
                    blocked = not address_allowed(request.url, base) or foreign_course(
                        request.url, request.post_data, a.kurs)
                    r.abort() if blocked else r.continue_()

                c.route("**/*", route)
                return c

            teacher = login(context(), base, *account(files, "TEACHER"))
            page = login(context(), base, *account(files, a.konto))
            run = Run(base, a.kurs, page, teacher)
            for step in steps:
                run.step(step)
            browser.close()
    except Refused as e:
        print(f"refused: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
