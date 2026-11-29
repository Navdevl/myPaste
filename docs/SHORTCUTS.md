# Shortcuts and features

## Keys

| Key | Action |
| --- | --- |
| ⇧⌘C | Open / close the strip |
| ⌘/ or the ⌨ button | Show / hide the shortcut bar |
| ← → / ↑ ↓ | Select card / switch History and pinboard tabs |
| ⇧⌘C again, ⌃Tab / ⌃⇧Tab | Next / previous board |
| ⌃⌃ (double-tap Control) | Pin picker for the selected card; outside the strip, for your latest copy |
| ⌘↑ ⌘↓ (Home/End) | First / last card |
| Tab / ⇧Tab | Accept the faded completion in the search field; otherwise cycle the type filter |
| ⌥0–9 | History / Nth pinboard |
| ↩ / ⇧↩ | Paste / paste as plain text |
| ⌘1–9 (⇧ for plain) | Quick paste the Nth card |
| Space | Quick Look |
| ⌘⇧⌫ | Delete card (⌘Z undoes, up to 10, for 10 s) |
| ⌘⌫ / ⌥⌫, ⌘A ⌘X ⌘V ⌘Z | Edit text in the search field (⌘C copies selected text there, otherwise the card) |
| ⌘P / ⌘⇧P | Pin to last pinboard (or unpin) / pick a pinboard |
| ⌘O | Open link / show file in Finder |
| ⌘C / ⌥⌘C | Copy / copy as plain text, without pasting |
| ⌘I | Info |
| ⌘J | Smart action: open a GitHub PR or issue, decode a JWT, convert a timestamp |
| ⌘K | Actions: JSON/SQL formatting, text cleanup, case, URL cleanup, encode/decode, hashes, epoch ↔ IST |
| ⌘M | Card panel: every action for the selected card with its key; type to filter (the ⋯ button on a card opens it too) |
| ⌘R ⌘T ⌘E | Rename / tags / edit text |
| ⌘N | New pinboard |

Hold ⇧ in the strip for plain-text mode: ↩, ⌘1–9 and double-click all paste without formatting.
Hover a card to get its ✕ delete button and ⌘1–9 badge; the smart-action chip shows its ⌘J key.
The hint line at the bottom right always lists the usual keys for the selected card; ⌘M opens its menu with the rest.
On its left, a tip about a power feature changes each time the strip opens.
Drag a card onto a pinboard tab to pin it. Right-click a card for everything else.

## Search

Search covers History and every pinboard, whichever tab is open (Settings → Appearance → Pinboards →
Search everywhere). Words match text, titles, file names, link titles and text in images, ignoring case, and
also the start of a word in the clip's source app or type: `slack naveen` finds clips copied from Slack that
mention Naveen.

Results are ordered best match first, then most recent. For `the account opens`:

1. the whole phrase: `the account opens`; with punctuation, `_ - . /` or camelCase between the words
   (`account_opens`) just below
2. part of the phrase: two or more of the words side by side in the typed order (`the account`,
   `account opens`), longer parts first. These show even when the other words are missing.
3. every word, apart: closer together, in the typed order and on one line rank higher. Connecting words
   (and, the, of, to…) may be missing.

Within each, whole words beat parts of words (`tom` before `tomorrow`). A clip with just one of the words isn't
shown. A word that only matched the app or type (`link`, `slack`) drops out of the phrase, and the clip ranks
just below the same match in the text.

While searching, cards show the matching part of long clips (a couple of lines above the match). The phrase
that matched, or the longest part of it, is highlighted strongly, your other words lightly, and lone
connecting words not at all, and link cards highlight it in the title and URL. Images matched by their text show a
caption with the match. Sensitive cards never get highlights or excerpts.

As you type, a faded completion finishes the word from words in your history (never from sensitive clips),
and also `/kinds`, `@apps` and `#tags`; Tab accepts it.

- `/img` `/link` `/code` `/text` `/rich` `/file` `/color` `/email` `/phone` `/secret` filter by type (prefixes work: `/im`)
- `@slack` keeps only clips from that app (a plain `slack` also matches text that mentions it)
- `#tag` filters by tag

Tokens combine, e.g. `/code #sql users`.

## Snippets

A pinned item containing `{date}` `{time}` `{datetime}` `{clipboard}` `{uuid}` or `{cursor}` is expanded
when you paste it; the caret lands at `{cursor}`.

## Privacy

OTPs, API keys, JWTs, private keys and password-like text are blurred. PAN, Aadhaar, IFSC, UPI IDs, account
and card numbers are always masked in previews (e.g. `••••1234`). You can still find them by searching for
what they are ("ifsc", "api key"). They follow normal retention unless you set Settings → History → Sensitive
items → Delete after (off by default); pinned items never expire.

## Everything else

- **Sounds:** Settings → Appearance → Sounds. Pick from six built-in sounds or use your own audio file.
- **Backup:** Settings → Backup exports your pinboards (optionally history) as a `.mypaste` file. Sensitive items are never exported.
