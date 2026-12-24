"""Which files of a folder a script wrote last (the Python twin of made_files.gd, same file):
<folder>/generated.json = {"about": …, "files": {"dwarf/card.svg": sha256}}.
A file that looks different now was changed by hand: the script leaves it alone and names it, --force overwrites it.

    made = MadeFiles(folder, force="--force" in sys.argv)
    made.write("dwarf/card.svg", text or bytes)     # False = changed by hand, left as it is
    made.tidy("dwarf/")                             # files it wrote there earlier, but not this time
    made.save()
"""
import hashlib
import json
import os

FILE = "generated.json"
ABOUT = "Written by the tools: SHA-256 of every file as it was made. A file with another hash was changed by hand and stays."


class MadeFiles:
    def __init__(self, folder, force=False):
        self.folder, self.force = folder, force
        self.files, self.changed, self._now = {}, [], set()
        try:
            with open(self.path(FILE), encoding="utf-8") as fh:
                self.files = dict(json.load(fh)["files"])
        except (OSError, ValueError, KeyError, TypeError):
            pass

    def path(self, rel):
        return os.path.join(self.folder, *rel.split("/"))

    def _hash(self, rel):
        try:
            with open(self.path(rel), "rb") as fh:
                return hashlib.sha256(fh.read()).hexdigest()
        except FileNotFoundError:
            return ""

    def write(self, rel, content):
        data = content.encode("utf-8") if isinstance(content, str) else content
        self._now.add(rel)
        there, new = self._hash(rel), hashlib.sha256(data).hexdigest()
        if there not in ("", new, self.files.get(rel)) and not self.force:
            self.changed.append(rel)
            return False
        if there != new:
            os.makedirs(os.path.dirname(self.path(rel)), exist_ok=True)
            with open(self.path(rel), "wb") as fh:
                fh.write(data)
        self.files[rel] = new
        return True

    def tidy(self, prefix):
        for rel in [r for r in self.files if r.startswith(prefix) and r not in self._now]:
            if self._hash(rel) == self.files[rel]:
                for p in (self.path(rel), self.path(rel) + ".import"):
                    if os.path.exists(p):
                        os.remove(p)
            del self.files[rel]            # changed by hand: it is the user's file now

    def save(self):
        with open(self.path(FILE), "w", encoding="utf-8") as fh:
            fh.write(json.dumps({"about": ABOUT, "files": dict(sorted(self.files.items()))}, ensure_ascii=False, indent="\t") + "\n")
        for rel in self.changed:
            print("CHANGED BY HAND, left as it is (--force overwrites):", self.path(rel))
