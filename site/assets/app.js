"use strict";

const $ = (id) => document.getElementById(id);

if ($("q")) {
  const input = $("q");
  const body = $("spins");
  const rows = [...body.rows].map((row) => {
    const text = (selector) => row.querySelector(selector)?.textContent ?? "";
    return {
      row,
      newest: row.querySelector("time")?.dateTime ?? "",
      stars: Number(row.querySelector("data")?.value ?? -1),
      text: [".name", ".owner", ".description"].map(text).join("\n").toLowerCase(),
    };
  });
  const noun = (count) => (count === 1 ? "spin" : "spins");

  const filter = () => {
    const query = input.value.trim();
    const words = query.toLowerCase().split(/\s+/);
    let shown = 0;
    for (const { row, text } of rows) {
      row.hidden = !words.every((word) => text.includes(word));
      if (!row.hidden) shown += 1;
    }
    $("count").textContent = query
      ? `${shown} of ${rows.length} ${noun(rows.length)}`
      : `${rows.length} ${noun(rows.length)}`;
    $("query").textContent = query;
    $("empty").hidden = shown > 0;
    body.parentElement.hidden = shown === 0;

    const url = new URL(location);
    if (query) url.searchParams.set("q", query);
    else url.searchParams.delete("q");
    history.replaceState(null, "", url);
  };

  const sort = (button) => {
    for (const other of document.querySelectorAll("[data-sort]")) {
      other.setAttribute("aria-pressed", String(other === button));
    }
    // rows keeps the order by name, which also settles ties.
    const key = button.dataset.sort;
    const sorted = key === "name"
      ? rows
      : [...rows].sort((a, b) => (a[key] < b[key]) - (a[key] > b[key]));
    body.append(...sorted.map(({ row }) => row));
  };

  input.addEventListener("input", filter);
  $("clear").addEventListener("click", () => {
    input.value = "";
    filter();
    input.focus();
  });
  for (const button of document.querySelectorAll("[data-sort]")) {
    button.addEventListener("click", () => sort(button));
  }
  document.addEventListener("keydown", (event) => {
    if (event.key !== "/" || event.ctrlKey || event.metaKey || event.altKey || event.target === input) return;
    event.preventDefault();
    input.focus();
    input.select();
  });

  $("controls").hidden = false;
  input.value = new URLSearchParams(location.search).get("q") ?? "";
  if (input.value) filter();
}

if ($("copy")) {
  const button = $("copy");
  let timer;
  button.hidden = false;
  button.addEventListener("click", async () => {
    clearTimeout(timer);
    let copied = true;
    try {
      await navigator.clipboard.writeText($("command").textContent);
    } catch {
      copied = false;
      getSelection().selectAllChildren($("command"));
    }
    button.textContent = copied ? "Copied" : "Copy";
    $("copied").classList.toggle("sr-only", copied);
    $("copied").textContent = copied
      ? "Command copied"
      : "Could not copy. The command is selected, so you can copy it yourself.";
    if (copied) {
      timer = setTimeout(() => {
        button.textContent = "Copy";
        $("copied").textContent = "";
      }, 3000);
    }
  });
}
