"""Run with: python3 -m unittest discover .github/scripts"""

import contextlib
import io
import json
import unittest
from unittest import mock

import check_repo_owner as check

ALICE = {"login": "alice", "id": 1}
PULL = {
    "number": 7,
    "user": ALICE,
    "head": {"sha": "HEAD"},
    "base": {"ref": "main"},
}


def toml(repo):
    return f'name = "x"\nrepo = "{repo}"\n'.encode()


def repo(login, id, type="User"):
    return json.dumps({"owner": {"login": login, "id": id, "type": type}}).encode()


RESPONSES = {
    "repos/alice/x": repo("alice", 1),
    "repos/bob/x": repo("bob", 2),
    "repos/acme/x": repo("acme", 3, "Organization"),
    "orgs/acme/public_members/alice": b"",
    "repos/other/x": repo("other", 4, "Organization"),
    # Transferred from alice to acme: the API follows the redirect.
    "repos/alice/moved": repo("acme", 3, "Organization"),
}


class CheckPullRequestTest(unittest.TestCase):
    def problems(self, files, head=None, base=None):
        responses = dict(RESPONSES)
        for start in range(0, len(files) + 1, 100):
            responses[
                f"repos/i/i/pulls/7/files?per_page=100&page={start // 100 + 1}"
            ] = json.dumps(files[start : start + 100]).encode()
        for ref, contents in (("HEAD", head), ("main", base)):
            for path, body in (contents or {}).items():
                responses[f"repos/i/i/contents/{path}?ref={ref}"] = body
        with (
            mock.patch.object(check, "api", lambda path, **_: responses.get(path)),
            contextlib.redirect_stdout(io.StringIO()),
        ):
            return check.check_pull_request("i/i", PULL)

    def added(self, body):
        return self.problems(
            [{"filename": "packages/x.toml", "status": "added"}],
            head={"packages/x.toml": body},
        )

    def assertProblem(self, problems, text):
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(text, problems[0][1])

    def test_owner(self):
        for url in ("alice/x", "alice/x.git", "alice/x/"):
            self.assertEqual(self.added(toml(f"https://github.com/{url}")), [])

    def test_public_organization_member(self):
        self.assertEqual(self.added(toml("https://github.com/acme/x")), [])

    def test_transferred_repository(self):
        self.assertEqual(self.added(toml("https://github.com/alice/moved")), [])

    def test_someone_elses_repository(self):
        self.assertProblem(self.added(toml("https://github.com/bob/x")), "owned by bob")

    def test_not_an_organization_member(self):
        self.assertProblem(
            self.added(toml("https://github.com/other/x")), "not a public member"
        )

    def test_missing_repository(self):
        self.assertProblem(
            self.added(toml("https://github.com/alice/none")), "does not exist"
        )

    def test_unsupported_urls(self):
        for url in (
            "https://gitlab.com/alice/x",
            "https://github.com.evil.example/alice/x",
            "https://github.com/alice/..",
            "https://github.com/alice/x/../../bob/x",
            "https://github.com/alice/x?y",
        ):
            self.assertProblem(self.added(toml(url)), "cannot be checked")

    def test_invalid_files(self):
        self.assertProblem(self.added(b"repo = "), "not valid TOML")
        self.assertProblem(self.added(b"\xff"), "not valid TOML")
        self.assertProblem(self.added(b'name = "x"'), "`repo` is missing")

    def test_repointing_someone_elses_package(self):
        problems = self.problems(
            [{"filename": "packages/x.toml", "status": "modified"}],
            head={"packages/x.toml": toml("https://github.com/alice/x")},
            base={"packages/x.toml": toml("https://github.com/bob/x")},
        )
        self.assertProblem(problems, "owned by bob")

    def test_removing_someone_elses_package(self):
        problems = self.problems(
            [{"filename": "packages/x.toml", "status": "removed"}],
            base={"packages/x.toml": toml("https://github.com/bob/x")},
        )
        self.assertProblem(problems, "owned by bob")

    def test_moving_someone_elses_package_away(self):
        problems = self.problems(
            [
                {
                    "filename": "old/x.toml",
                    "previous_filename": "packages/x.toml",
                    "status": "renamed",
                }
            ],
            base={"packages/x.toml": toml("https://github.com/bob/x")},
        )
        self.assertProblem(problems, "owned by bob")

    def test_other_files_are_ignored(self):
        self.assertEqual(
            self.problems([{"filename": "README.md", "status": "modified"}]), []
        )

    def test_every_page_of_files_is_checked(self):
        files = [{"filename": f"{n}.md", "status": "added"} for n in range(100)]
        files.append({"filename": "packages/x.toml", "status": "added"})
        problems = self.problems(
            files, head={"packages/x.toml": toml("https://github.com/bob/x")}
        )
        self.assertProblem(problems, "owned by bob")


if __name__ == "__main__":
    unittest.main()
