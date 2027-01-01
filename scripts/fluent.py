"""Reads the Fluent translations in `i18n/` and brings in new ones from the other Sonora apps.

Every locale has one file there, `i18n/<locale>.ftl`, named as the desktop names the locale. The files belong
to this app and are edited by hand. What a locale lacks is drawn in English.

    fluent.py sync CHECKOUT [KEY...]

CHECKOUT is a checkout of the desktop or of the other phone app. The KEYs are added in every language, and a
locale that lacks a message takes it from there if the English text is the same in both apps.

`desktop.lock` holds the commit of the desktop that was synced last. A message that is still worded as it was in
that commit follows the desktop, and one that was edited here is left alone, as are the translations of an English
text that was edited here. Nothing is ever removed.

The phones draw their texts through the resources of the system, so a message may choose between plural
forms once and nothing else. A variant for a number, such as `[1]`, becomes a message of its own that
ends in the number, since the systems have no such form.
"""
import io
import re
import subprocess
import sys
import tarfile
from pathlib import Path
from typing import NamedTuple

ROOT = Path(__file__).resolve().parent.parent / "i18n"
SOURCE = "en-US"
LOCK = ROOT / "desktop.lock"
DESKTOP = "assets/i18n"
CATEGORIES = ("zero", "one", "two", "few", "many", "other")
START = re.compile(r"(-?[a-zA-Z][\w-]*) *=")
PLACEABLE = re.compile(r'\{\s*(?:\$(?P<var>[\w-]+)|(?P<ref>-?[a-zA-Z][\w-]*)|"(?P<text>[^"]*)")\s*\}')
SELECT = re.compile(r"\{\s*\$([\w-]+)\s*->")
VARIANT = re.compile(r"\s*(\*?)\[\s*([\w.-]+)\s*\]")


class Var(NamedTuple):
    """A place in a message that the app fills in."""

    name: str


class Message(NamedTuple):
    """A message as the systems take it.

    `forms` holds the parts of every plural form, each a string or a `Var`. A message without a choice has
    the form `other` alone and no `count`, which otherwise names the variable that chooses.
    """

    forms: dict
    count: str | None = None

    def args(self):
        """The variables it shows, in the order they first stand in it."""
        names = [part.name for form in reversed(self.forms.values()) for part in form if isinstance(part, Var)]
        return list(dict.fromkeys(names))


class Unsupported(Exception):
    """A message that uses more of Fluent than the systems can hold."""


def pieces(text):
    """A file as pairs of a key and its lines, which joined are the file again. Lines outside of messages, such as
    comments, have the key None."""
    found, inside = [], False
    for line in text.splitlines(keepends=True):
        if start := START.match(line):
            found.append((start[1], line))
            inside = True
        elif inside and (not line.strip() or line[0] in " }"):
            found[-1] = (found[-1][0], found[-1][1] + line)
        else:
            found.append((None, line))
            inside = False
    return found


def entries(text):
    """The source of every message in a file by its key, comments left out."""
    return {key: source.rstrip() + "\n" for key, source in pieces(text) if key}


def closing(text, start):
    """Where the placeable that opens at `start` ends."""
    depth, at = 0, start
    while at < len(text):
        if text[at] == '"':
            at = text.index('"', at + 1)
        depth += {"{": 1, "}": -1}.get(text[at], 0)
        at += 1
        if depth == 0:
            return at
    raise Unsupported("a brace is left open")


def variants(text):
    """The variants of a choice as pairs of name and pattern, the default one under `other` too."""
    found, at = [], 0
    while head := VARIANT.match(text, at):
        at = begin = head.end()
        while at < len(text) and not VARIANT.match(text, at):
            at = closing(text, at) if text[at] == "{" else at + 1
        found.append((head[2], text[begin:at]))
        if head[1] and head[2] != "other":
            found.append(("other", text[begin:at]))
    return found


def pattern(source):
    """The text of a message without its key and the indentation of its lines."""
    lines = source.split("=", 1)[1].strip().split("\n")
    return "\n".join([lines[0], *(line.strip() for line in lines[1:])])


def resolve(text, sources, depth=0):
    """Splits a pattern into its forms by name, and the variable that chooses between them."""
    if depth > 8:
        raise Unsupported("it refers to itself")
    forms, count, at, plain = {None: []}, None, 0, 0

    def add(part):
        for form in forms.values():
            form.append(part)

    while (at := text.find("{", at)) >= 0:
        add(text[plain:at])
        end = closing(text, at)
        inner = text[at:end]
        if simple := PLACEABLE.fullmatch(inner):
            if simple["var"]:
                add(Var(simple["var"]))
            elif simple["ref"]:
                if simple["ref"] not in sources:
                    raise Unsupported(f"it refers to {simple['ref']}, which is not there")
                named, chosen = resolve(pattern(sources[simple["ref"]]), sources, depth + 1)
                if chosen:
                    raise Unsupported("it refers to a message with a choice")
                for part in named[None]:
                    add(part)
            else:
                add(simple["text"])
        elif choice := SELECT.match(inner):
            if count:
                raise Unsupported("it chooses twice")
            count, before, forms = choice[1], forms[None], {}
            for name, inside in variants(inner[choice.end():-1]):
                parts, nested = resolve(inside.strip(), sources, depth + 1)
                if nested:
                    raise Unsupported("a choice stands inside another")
                forms[name] = [*before, *parts[None]]
        else:
            raise Unsupported(f"it holds {inner}")
        at = plain = end
    add(text[plain:])
    return forms, count


def joined(parts, **known):
    """Parts with their neighbouring strings made one, and the variables in `known` written out."""
    done = []
    for part in parts:
        if isinstance(part, Var) and part.name in known:
            part = known[part.name]
        if isinstance(part, str) and done and isinstance(done[-1], str):
            done[-1] += part
        elif part != "":
            done.append(part)
    return done


def messages(key, sources):
    """The messages `key` stands for: itself, and one for every number it has a variant of."""
    forms, count = resolve(pattern(sources[key]), sources)
    if count is None:
        return {key: Message({"other": joined(forms[None])})}
    numbers = {name: form for name, form in forms.items() if name.isdigit()}
    plural = {name: joined(forms[name]) for name in CATEGORIES if name in forms}
    if strange := set(forms) - set(numbers) - set(plural):
        raise Unsupported(f"it chooses by {', '.join(sorted(strange))}")
    return {
        key: Message(plural, count),
        **{f"{key}-{name}": Message({"other": joined(form, **{count: name})}) for name, form in numbers.items()},
    }


def path(locale):
    """The file of a locale."""
    return ROOT / f"{locale}.ftl"


def read(locale):
    """The source of every message of a locale by its key."""
    return entries(path(locale).read_text(encoding="utf-8")) if path(locale).exists() else {}


def locales():
    """The ids of all locales, English first."""
    names = sorted(file.stem for file in ROOT.glob("*.ftl"))
    return [SOURCE, *(name for name in names if name != SOURCE)]


def load():
    """The messages of every locale by its id. English decides which there are and what each is given, and
    what does not fit it is left out with a warning."""
    english, found = {}, {}
    for locale in locales():
        sources, fitting = read(locale), {}
        for key in sources:
            if key.startswith("-"):
                continue
            try:
                made = messages(key, sources)
            except Unsupported as reason:
                if locale == SOURCE:
                    sys.exit(f"i18n: {locale}/{key} cannot be used: {reason}")
                print(f"i18n: {locale}/{key} stays in English: {reason}", file=sys.stderr)
                continue
            for name, message in made.items():
                wanted = english.get(name, message if locale == SOURCE else None)
                if wanted is None:
                    # A number English has no variant of is a plural form like any other there.
                    if name in sources:
                        print(f"i18n: {locale}/{name} is not in English", file=sys.stderr)
                elif message.count and not wanted.count or set(message.args()) - set(wanted.args()):
                    print(f"i18n: {locale}/{name} stays in English: it is given {wanted.args()}", file=sys.stderr)
                else:
                    fitting[name] = message
        if locale == SOURCE:
            english = fitting
        for name, message in english.items():
            base, _, number = name.rpartition("-")
            if name not in fitting and number.isdigit() and base in fitting:
                forms = fitting[base].forms
                form = forms.get("one" if number == "1" else "other", forms["other"])
                known = {english[base].count: number} if english[base].count else {}
                fitting[name] = Message({"other": joined(form, **known)})
        found[locale] = fitting
    return found


def git(checkout, *command):
    """What a git command prints in a checkout, or None if it fails."""
    done = subprocess.run(["git", "-C", checkout, *command], capture_output=True)
    return done.stdout if done.returncode == 0 else None


def desktop_messages(checkout, commit):
    """The source of every message of the desktop at a commit, by locale and key."""
    packed = git(checkout, "archive", "--format=tar", commit, DESKTOP)
    if packed is None:
        sys.exit(f"i18n: {checkout} lacks the commit {commit}, get it with git fetch origin {commit}")
    found = {}
    with tarfile.open(fileobj=io.BytesIO(packed)) as files:
        for file in sorted(files.getmembers(), key=lambda file: file.name):
            if file.name.endswith(".ftl"):
                locale = Path(file.name).parent.name
                found.setdefault(locale, {}).update(entries(files.extractfile(file).read().decode("utf-8")))
    return found


def parted(source):
    """The lines of a message, and the blank ones after them."""
    end = source.index("\n", len(source.rstrip())) + 1
    return source[:end], source[end:]


def write(locale, taken, order):
    """Puts the messages in `taken` into the file of a locale. A new one goes after the message that comes before
    it in `order`, and everything else in the file stays as it is."""
    found = pieces(path(locale).read_text(encoding="utf-8")) if path(locale).exists() else []
    if found and not found[-1][1].endswith("\n"):
        found[-1] = (found[-1][0], found[-1][1] + "\n")
    at = None
    for key in order:
        here = next((index for index, (name, _) in enumerate(found) if name == key), None)
        if key in taken:
            if here is None:
                here = len(found) if at is None else at + 1
                gap = ""
                if at is not None:
                    name, before = found[at]
                    before, gap = parted(before)
                    found[at] = (name, before)
                found.insert(here, (key, taken[key] + gap))
            else:
                found[here] = (key, taken[key] + parted(found[here][1])[1])
        at = at if here is None else here
    path(locale).write_text("".join(source for _, source in found), encoding="utf-8")


def sync(checkout, added):
    """Brings in the messages of another app, as the head of this file describes."""
    commit, before = None, {}
    if (Path(checkout) / DESKTOP).is_dir():
        commit = (git(checkout, "rev-parse", "HEAD") or sys.exit(f"i18n: {checkout} is no git checkout")).decode().strip()
        theirs = desktop_messages(checkout, commit)
        if LOCK.exists():
            before = desktop_messages(checkout, LOCK.read_text(encoding="utf-8").strip())
    else:
        files = (Path(checkout) / "i18n").glob("*.ftl")
        theirs = {file.stem: entries(file.read_text(encoding="utf-8")) for file in files}
    if SOURCE not in theirs:
        sys.exit(f"i18n: {checkout} has no translations to sync")
    source, source_before, english = theirs[SOURCE], before.get(SOURCE, {}), read(SOURCE)
    if unknown := set(added) - set(source):
        sys.exit(f"i18n: {checkout} has no {', '.join(sorted(unknown))}")

    taken = {
        key: text for key, text in source.items()
        if (key in added if key not in english else english[key] == source_before.get(key) != text)
    }
    if taken:
        write(SOURCE, taken, list(source))
    english = read(SOURCE)
    for locale in sorted({*theirs, *locales()} - {SOURCE}):
        mine, old, offered = read(locale), before.get(locale, {}), theirs.get(locale, {})
        new = {
            key: text for key, text in offered.items()
            if key in english and source.get(key) == english[key] and mine.get(key) in (None, old.get(key)) and mine.get(key) != text
        }
        for key in taken:
            if key in mine and key not in new and mine[key] != offered.get(key):
                print(f"i18n: {locale}/{key} may be outdated, its English text has changed", file=sys.stderr)
        if new:
            write(locale, new, list(english))
    if commit:
        LOCK.write_text(f"{commit}\n", encoding="utf-8")
    found = load()
    for locale, texts in found.items():
        print(f"{locale}: {len(texts)} of {len(found[SOURCE])}")


if __name__ == "__main__":
    if len(sys.argv) < 3 or sys.argv[1] != "sync":
        sys.exit("usage: fluent.py sync CHECKOUT [KEY...]")
    sync(sys.argv[2], sys.argv[3:])
