# Link browser

A KOReader plugin that opens web pages **inside the reader**, in a small modal
browser — no hand-off to an external app. Tap a link in an EPUB/PDF and it
fetches the page, cleans it up, and draws it with KOReader's built-in HTML
widget (`ScrollHtmlWidget`).

There is **no JavaScript and no browser engine**. The page is fetched as raw
HTML, sanitized down to readable content, and rendered as static markup. It is
meant for articles, docs, and reference pages — not app-like sites.

## How it works

1. You tap an external link in a document.
2. The plugin offers **"Open in Link browser"** in the external-link dialog.
3. The page is fetched (http/https only, 2 MB cap), sanitized, and shown in a
   centered modal with a title bar and buttons.
4. Links inside the page are tappable and push onto an in-page history stack.
<img width="1860" height="2480" alt="Reader_BI’s Second Unbundling pdf_p1_2026-12-22_135122" src="https://github.com/user-attachments/assets/e005ee7f-b294-4e89-8e0b-f405a46fbc60" />


## Installation

1. Copy the `linkbrowser.koplugin` folder into your KOReader plugins directory:

   ```
   koreader/plugins/linkbrowser.koplugin/
   ```

2. Restart KOReader (or use **Tools → Developer → Restart KOReader**).
3. The plugin appears under **Menu → Link browser**.

## Usage

### Opening a link
- Tap any external link in a book. In the dialog that appears, choose
  **"Open in Link browser"**.

### Direct-tap mode (optional)
- Open **Menu → Link browser → Toggle direct tap: OFF/ON**.
- When **ON**, tapping an external link opens it directly in the Link browser
  instead of the default dialog. Toggle it off to restore KOReader's original
  link behavior.

### In the browser modal
| Button | Action |
|--------|--------|
| **◀ Back** | Go back one page in history |
| **A− / A+** | Decrease / increase text size (remembered between sessions) |
| **Reload** | Re-fetch the current page |
| **QR** | Show the current URL as a QR code |
| **Close** | Close the browser |

### Menu → Link browser
- **Toggle direct tap** — enable/disable direct-tap mode.
- **History** — view the last 20 visited pages.
- **Clear history** — wipe the in-memory history.

## Text size

- Default text size is **24** (matches KOReader's built-in HTML widget default).
- Tap **A+ / A−** to adjust; the chosen size is saved and becomes the default
  the next time you open the browser. Range: 12–48.

## Limitations

- **No JavaScript.** Pages that require it will show a notice; use a phone or
  desktop for those.
- **No images.** `<img>` tags are replaced with their alt text.
- **Partial CSS.** KOReader's MuPDF-backed widget supports only a subset of CSS.
  Layout may differ from a real browser.
- **Plain http/https only.** Other schemes (file://, etc.) are not fetched.
- **Size caps.** Fetches are capped at 2 MB; sanitized content at 500 KB.
- **Session history.** The history stack is in-memory and cleared when KOReader
  exits.

## Files

| File | Purpose |
|------|---------|
| `_meta.lua` | Plugin metadata shown in the plugin manager |
| `main.lua` | Plugin logic: link hooks, settings, history, menu |
| `browserview.lua` | The modal browser widget |
| `fetcher.lua` | HTTP fetching with redirects, content-type checks, size caps |
| `sanitizer.lua` | Strips scripts/styles/nav, extracts main content, absolutizes links |

## Compatibility

- Written and verified against KOReader commit `37c3f53` (5 Dec 2026).
- Hook points (`addToExternalLinkDialog`, `onGoToExternalLink`,
  `ScrollHtmlWidget`, `Trapper`, `socketutil`) were checked against that
  source. If you're on a different KOReader version, these names may have
  shifted — compare before reporting issues.

## Notes

- This is an in-app reader browser, deliberately different from
  `webbrowser.koplugin` (which converts pages to Markdown via Jina AI's
  gateway). Use whichever suits the page; they solve the same problem
  differently.
