"""Check that a pull request's author owns the repositories it registers.

For every packages/*.toml the pull request touches, the author must be the
owner of `repo`, or a public member of the organization that owns it. The
`repo` already on the base branch is checked too, so an existing package
cannot be repointed or removed by someone else.
"""

import json
import os
import re
import sys
import tomllib
import urllib.error
import urllib.parse
import urllib.request

REPO_URL = re.compile(
    r"https://github\.com/([A-Za-z0-9-]+)/([A-Za-z0-9._-]+?)(?:\.git)?/?"
)


class CheckError(Exception):
    """A reason the author cannot be confirmed as an owner."""


def api(path, accept="application/vnd.github+json"):
    """GET a GitHub API path. Returns the body, or None on 404."""
    base = os.environ.get("GITHUB_API_URL", "https://api.github.com")
    request = urllib.request.Request(
        f"{base}/{path}",
        headers={
            "Accept": accept,
            "Authorization": f"Bearer {os.environ['GITHUB_TOKEN']}",
            "User-Agent": "check-repo-owner",
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            return response.read()
    except urllib.error.HTTPError as error:
        if error.code == 404:
            return None
        raise


def is_package(path):
    return path.startswith("packages/") and path.endswith(".toml")


def changed_packages(index, number):
    """Yields (path on the base branch, path in the pull request or None)."""
    page = 1
    while True:
        files = json.loads(
            api(f"repos/{index}/pulls/{number}/files?per_page=100&page={page}")
        )
        for file in files:
            new = file["filename"]
            old = file.get("previous_filename", new)
            if is_package(new) or is_package(old):
                yield old, None if file["status"] == "removed" else new
        if len(files) < 100:
            return
        page += 1


def registered_repo(index, path, ref):
    """The `repo` of a package file at `ref`, or None if there is no file."""
    body = api(
        f"repos/{index}/contents/{urllib.parse.quote(path)}"
        f"?ref={urllib.parse.quote(ref, safe='')}",
        accept="application/vnd.github.raw+json",
    )
    if body is None:
        return None
    try:
        repo = tomllib.loads(body.decode()).get("repo")
    except ValueError as error:
        raise CheckError(f"not valid TOML: {error}") from None
    if not isinstance(repo, str):
        raise CheckError("`repo` is missing or not a string")
    return repo


def check_owner(author, url):
    """Raises CheckError unless `author` owns the repository at `url`."""
    match = REPO_URL.fullmatch(url)
    if not match or match[2] in (".", ".."):
        raise CheckError(
            f"{url!r} is not a https://github.com/<owner>/<name> URL, "
            "so its owner cannot be checked"
        )
    # A renamed or transferred repository redirects to where it lives now.
    body = api(f"repos/{match[1]}/{match[2]}")
    if body is None:
        raise CheckError(f"{url} does not exist or is not public")
    owner = json.loads(body)["owner"]
    if owner["id"] == author["id"]:
        return
    login = author["login"]
    if owner["type"] != "Organization":
        raise CheckError(f"{url} is owned by {owner['login']}, not by {login}")
    if api(f"orgs/{owner['login']}/public_members/{login}") is None:
        raise CheckError(
            f"{login} is not a public member of {owner['login']}, which owns "
            f"{url}. If you are a member, make your membership public at "
            f"https://github.com/orgs/{owner['login']}/people and ask a "
            "maintainer to re-run this check"
        )


def check_pull_request(index, pull):
    """Returns a list of (path, problem)."""
    problems = []
    for old, new in changed_packages(index, pull["number"]):
        path = new or old
        try:
            urls = []
            if new and is_package(new):
                url = registered_repo(index, new, pull["head"]["sha"])
                if url is None:
                    raise CheckError("could not be read from the pull request")
                urls.append(url)
            if is_package(old):
                url = registered_repo(index, old, pull["base"]["ref"])
                if url is not None and url not in urls:
                    urls.append(url)
            for url in urls:
                check_owner(pull["user"], url)
        except CheckError as error:
            problems.append((path, str(error)))
        else:
            print(f"ok: {path!r}")
    return problems


def escape(text):
    return text.replace("%", "%25").replace("\r", "%0D").replace("\n", "%0A")


def main():
    with open(os.environ["GITHUB_EVENT_PATH"], encoding="utf-8") as file:
        event = json.load(file)
    problems = check_pull_request(
        event["repository"]["full_name"], event["pull_request"]
    )
    for path, problem in problems:
        print(f"::error title=Repo owner not confirmed::{escape(f'{path}: {problem}')}")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
