# Journal: how the build differs from the Journal Module Spec

Compared with `files/Journal/EmpathOS Journal Module Spec.md` and its mockups. Part 1 lists where the build does
something differently. Part 2 lists what the spec doesn't cover but the build had to decide.

## 1. Different from the spec or mockups

- **No bottom navigation bar; the journal has a back arrow instead.**
  - Why: the rest of the app has no bottom bar, so the journal uses the mockup look only inside its own screens.
- **Some colours are slightly darker than in the mockups.** This covers the grey dates and labels, the lightest grey
  (hints, checkbox and PIN-dot outlines) and the bookmark orange.
  - Why: the mockup values were below the WCAG contrast minimums (4.5:1 for text, 3:1 for icons and outlines). The
    new shades look the same at a glance.
- **Forgot PIN removes the PIN rather than letting you choose a new one.** The email link opens a small web page
  (`empathos-pin-reset.web.app`) that turns the lock off. The app then says "Your journal PIN was removed" and the
  user can lock it again from the menu.
  - Why: a Firebase email sign-in link needs no mail server or codes, and proves the person owns the account.
    Removing the PIN is simpler and safer than setting a new one on a web page.
- **"Save folder to phone" asks where to save, using Android's folder picker.** The spec only says "saved to the
  phone".
  - Why: the user wanted to choose the place. The picker opens where they saved last time, or in Documents the first
    time. Android 11 and later won't let an app use the Download folder itself, only folders inside it.
- **Voice turns speech into text on the phone (sherpa-onnx), with the words appearing live in a panel in the
  editor.** The spec only points to FR7.2–FR7.4.
  - Why: the audio never leaves the phone and is never stored, it works offline, and it costs nothing.
  - Trade-off: it is less accurate with accents and Urdu names, so the text is always editable before saving. The
    model takes about 20 seconds to load on the test tablet, so it loads ahead of time.
- **No voice notice.** The journal privacy notice covers voice instead.
  - Why: voice is now just a panel in the editor, and the audio stays on the phone.
- **Topics are not shown on each entry.** They appear only in Insights ("Things you wrote about") and to the
  therapist.
  - Why: the spec's entry screens have no topic chips.

## 2. Not in the spec, decided during the build

### Entries and editor

- **A reading screen.** Tapping an entry opens it for reading, with Bookmark, Edit and a More menu at the top, plus a
  line saying who can read it ("Only you can read this entry" or "Dr. X can read this entry").
  - Why: the spec says "opens it for reading" but doesn't design that screen. The More menu also gives a second way
    to reach Unshare and Delete besides long-press.
- **Untitled entries show their first three lines in dark text on the card.** Otherwise the card would repeat the
  same words as a title and an excerpt.
- **Leaving the editor with unsaved writing asks first (Discard or keep writing).** An entry that wasn't changed is
  not saved again.
- **The Share card hides while the format, prompt or voice panel is open.**
  - Why: the panel needs the room, and this matches the mockups.
- **How formatted text is stored:** a small JSON format (paragraphs, bullets, dashes and numbered lines, each run
  with bold, italic, underline, strikethrough and a colour number), plus a plain-text copy.
  - Why: the plain copy is used for search, Gemini topics and word counts. The formatted one is used by the app,
    the PDFs and the therapist portal.
- **A full-screen photo viewer.** Tap a photo to see it large, swipe between photos and pinch to zoom.

### Photos

- **Photos are stored in Firestore, compressed on the phone, not in Cloud Storage.** Each photo is its own document
  of up to about 850 KB, and a small thumbnail is kept on the entry.
  - Why: Cloud Storage needs a paid plan. Firestore also lets photos added offline upload later with their entry
    (FR7.8).

### Offline

- **Entries and photos written offline are kept on the phone and upload by themselves later.** The card shows a
  small cloud icon, "Waiting to upload", until then.
  - Why: this is FR7.8–FR7.9, and the spec asks that photos queue too. Ids are made on the phone, so an entry is
    never uploaded twice.

### Gemini

- **A journal privacy notice before first use.** It says where entries are stored, that Gemini reads entries to
  find topics, and what Google may do with that text on the free plan. It also links to the Safety Hub.
  - Why: FR2.9 requires a notice before the first journal capture. The spec only mentions the prompt notice.
- **Topics (stressors and events) are found by Gemini for each entry, from its text and photos.** They are found
  again when the entry is edited.
  - Why: they feed Insights ("Things you wrote about") and the therapist's view, and the spec says re-analysis
    should cover photos.
- **"Something that seemed to help" is written by Gemini from that week's entries.** It is saved and made again only when that week's entries change, and its "See entries" link opens the entries it came from.
  - Why: the spec names the note but not how it's made.
- **Generate prompt returns up to 3 questions.** If Gemini is busy, the user sees a message instead.

### Insights

- **Besides "This week", Insights also shows earlier weeks.**
  - Why: FR7.10 asks for insights history, and the spec says that history lives on this screen.
- **The current streak counts today only once you've written.** Not having written yet today doesn't break a
  streak; it resets only after a whole day with no entry.
  - Why: otherwise every streak would show 0 each morning.

### Lock

- **The PIN is never stored, only a salted PBKDF2 hash of it.**
- **The journal stays unlocked until you leave it; it asks for the PIN again the next time you open it.**
  - Why: this is the spec's "every time the journal is opened" without asking again on every screen inside it.
- **Once a PIN is set, the menu item reads "Journal Lock" and offers Change PIN or Turn off.**

### Sharing

- **"The therapist" means every therapist who has accepted a booking with the client.** With one, the app names them
  (for example "Dr. Ayesha"); with more, it says "your 2 therapists".
- **With no accepted booking, sharing isn't possible.** The share card explains why, and the menus say "Connect with
  a therapist to share entries".
- **The therapist portal shows shared entries with their formatting and photos, and a photo opens large.** It still
  shows nothing that isn't shared, and nothing once sharing stops.
  - Why: the spec covers only the client's side. The therapist should see entries as the client wrote them.

### Export

- **File names are made safe.** Characters that can't appear in file names are removed (`What/why?` becomes
  `What why.pdf`).
- **If a photo isn't on the phone and the phone is offline, the PDF uses its thumbnail.**

### Look and feel

- **The More menu and long-press menu dim the list behind them**, as in the mockups.
- **Touch targets are at least about 40–44 px** (search filter chips, font colour dots, the photo's remove button)
  without making them look bigger.
- **While entries load, the list shows card-shaped placeholders instead of a spinner.** Photos fade in as they load.
  All movement stops if the phone's reduce-motion setting is on.

### Not adopted

The spec's optional ideas were not built: biometric unlock, a mood check-in in the toolbar, and sorting or searching
by date. They can be added later without changing the stored data.
