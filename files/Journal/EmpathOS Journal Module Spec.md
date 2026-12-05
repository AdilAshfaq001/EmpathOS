# EmpathOS Journal Module Spec

Dec 5, 2026 · @adil

## Summary

The EmpathOS journal becomes a two-screen module modeled on Apple's Journal app: an entry list with search and a three-dot menu, and an entry editor with a formatting panel and a bottom toolbar for prompts, photos, camera and voice. It adds four things the current SRS (Mockup M7, FR7.1–FR7.10) does not have: rich-text formatting, photo attachments, a journal lock, and export with multi-select. The AI "Generate prompt" button replaces the SRS's fixed list of wellness prompts with questions drawn from what the user has already written or attached.

Design decisions below come from adil's brief. Apple Journal behaviour is cited from Apple's support pages and reviews (see Sources). Anything not settled is listed under Open questions, not decided here.

## How Apple Journal works

Apple Journal (iPhone since iOS 17.2, iPad and Mac since iOS 26) is a timeline of entries with a + button, a suggestion sheet, and a lean editor. The table covers the parts relevant to EmpathOS.

| Area | How Apple Journal does it |
| --- | --- |
| Home screen | Reverse-chronological timeline of entry cards (text preview, photo grid, location, audio). An Insights bar shows streaks, word counts and a calendar of journaled days. Since iOS 26 users can keep several journals, each with a name, colour and icon, plus a Places map and a Recently Deleted folder. |
| Search and filters | Search icon at the top. Finds entries by word or date, and filters by category: Bookmarked, Text Only, Photos, Audio, Places, Drawings and others. The three-dot menu also offers Sort By (entry date or moment date). |
| Lock | Turned on from the three-dot menu or Settings > Journal > Lock Journal. Uses the device passcode, Face ID or Touch ID, not a separate password. The lock can kick in immediately or after 1, 5 or 15 minutes away. |
| Export | Export All Journal Entries (in Settings) writes one ZIP with entries and their photos, locations and media to the Files app. Print, or save as PDF, works for one entry, all entries, or a date range. There is no per-entry export beyond print/PDF. |
| Create entry | + button at the bottom opens a sheet: start a blank entry, or pick a Recommended/Recent suggestion (photo groups, places, workouts, music) or a reflection prompt. |
| Editor formatting | Aa button opens bold, italic, underline, strikethrough and list styles (bulleted, dashed, numbered). There is no text colour picker. Optional entry title. |
| Editor toolbar | Row above the keyboard: Photos library, Camera, Voice recording, Location, State of Mind (mood, saved to Health), and suggestions. Up to 13 photos per entry; since iOS 26 photos can sit inline in the text, and drawings or handwriting can be added. |
| Voice | Records an audio clip attached to the entry; iOS 18 added transcription of the recording. The audio is kept. |
| Prompts | Reflection prompts are generic open questions ("What made you smile today?"). Suggestions are built on-device from photos, places, contacts and workouts, not from what the user wrote. |
| Entry actions | Three-dot menu on an entry: Edit date, Bookmark, Delete (recoverable from Recently Deleted). |

Reviewers' main complaints were limited filtering at launch, a bare editor, and weak link handling ([MacStories](https://www.macstories.net/reviews/apples-journal-app-journaling-for-all/)).

## Proposed EmpathOS journal flows

### 1. Journal home

The journal opens on a list of all saved entries, newest first. Each card shows date and time, the first lines of text, a photo thumbnail if one is attached, and a bookmark marker.

- **Search icon (top bar).** Opens a search field with a search field (matches words in titles and entries) and three filters: Bookmarked, Photos (entries with pictures), Shared with Therapist. Several filters can be on at once; an entry must match every filter that is on. Filters also combine with the search words.
- **Three-dot menu (top bar, beside search).** Expands to four items: Insights, Lock Journal, Export, Select Entries.
- **+ button (bottom right, floating).** Opens the Create Entry screen.
- **Tap an entry.** Opens it for reading.
- **Long-press an entry.** Opens a small menu: Edit, Add Bookmark (or Remove Bookmark), Share with Therapist (or Unshare with Therapist if the entry is already shared), Delete. Delete asks for confirmation and removes the entry immediately, as FR7.7 already requires. There is no Recently Deleted folder.

### 2. Three-dot menu actions

| Action | What it does |
| --- | --- |
| Insights | Opens the Insights screen inside the journal. Four tiles at the top: total entries this year, current journaling streak (consecutive calendar days with at least one entry; a missed day resets it to zero), longest streak ever reached, total words written. Below them, a This week card: a dot for each day written, chips for the things the user wrote about, and one "something that seemed to help" note with a See entries link to its source entries. This is the only place Insights appears; the home screen has no insights or streak strip. |
| Lock Journal | User sets a 4–6 digit PIN. From then on, the PIN is asked every time the journal is opened, before any entry or insight is shown. The same item later offers Change PIN and Turn Off Lock. **Forgot PIN** on the lock screen sends a reset link or code to the email the user logged in with. |
| Export | Exports every entry as one folder of per-entry PDFs, saved to the phone or shared through the share sheet (format below). |
| Select Entries | Puts the list into selection mode with a checkbox on each card and a bottom bar with **Delete** and **Export**. Delete asks for confirmation and removes the chosen entries immediately. A third button, Share to Therapist, works as described under Sharing several entries below. Export writes only the chosen entries, in the same folder-of-PDFs format. |

**Export format: a folder of PDFs.** Each export saves one folder (for example `EmpathOS Journal 2026-12-05`) to the phone, or shares it through the share sheet. Inside it, every entry is its own PDF named after the entry's title, such as `A good day.pdf`. Each PDF holds the title, date and time, the formatted text (bold, italic, underline, strikethrough, colours, lists) and the entry's photos. An entry with no title is named by its date and time, such as `2026-12-05 16-54.pdf`, and two entries with the same title get the date and time added. No password on the files: exporting is the user's choice.

**Sharing several entries (Select mode).** The Share button adapts to what is selected:

1. **None of the selected entries are shared:** the button reads Share to Therapist. Tapping it opens a short confirmation ("Share 3 entries with Dr. Ayesha?") and then shares them all.
2. **All of them are already shared:** the button reads Unshare with Therapist. Tapping it confirms ("Stop sharing 3 entries?") and removes the therapist's access to all of them.
3. **A mix:** the button reads Share to Therapist. The confirmation lists each entry as "Will be shared" or "Already shared", with Share N entries as the main button and Unshare all as a second option. Already-shared entries are left as they are when sharing.
4. **No therapist connected:** the button is greyed out with the hint "Connect with a therapist to share entries".

After either action, the list leaves Select mode and shows a short message such as "2 entries shared with Dr. Ayesha". This keeps one button for both directions and never unshares anything unless the user picks Unshare.

**Lock scope.** The lock covers the whole journal, including Insights, since Insights lives inside it. Entries the user has shared with a therapist stay visible to the therapist without any lock.

### 3. Create Entry screen

Top bar: back/cancel on the left, **Aa** and **Save** on the right. Below it, an optional **Title** line (as in Apple Journal), then the writing area filling the screen.

**Aa formatting panel** (slides up over the keyboard):

- Bold, Italic, Underline, Strikethrough ("cut").
- Font colour: a row of about 11 swatches (dark ink plus red, orange, yellow, green, teal, blue, indigo, purple, pink and brown), inspired by Apple Journal's palette. Exact values are not tied to Apple's.
- Lists: Bullets, Dashes, Numbered.

**Bottom toolbar** (sits above the keyboard):

1. **Generate prompt.** Sends the title, the text written so far and any attached photos to the Gemini model, which returns 2–3 questions or directions to write more about. Tapping one inserts it into the entry as a styled prompt line the user writes under.
   - **First use only:** the prompt area shows a short one-time notice instead, saying the entry's text and photos will be sent to Gemini to create prompts, with Accept and Not now buttons. Accept generates the prompt right away, and the notice never shows again. Not now closes the notice without sending anything; it shows again the next time the button is tapped.
   - Entry is empty (no text, no photo): "No writing prompt yet. To get personalized prompts, start writing or add a photo."
   - Something is there but nothing worth prompting on: "Couldn't generate a prompt. Write more content or add a photo."
2. **Add pictures.** Opens the phone gallery to attach photos, up to 5 per entry. Attached photos appear in a dedicated strip below the text area, not inside the text.
3. **Camera.** Opens the camera to take a photo and attach it.
4. **Voice entry.** Records speech and turns it into text in the entry, following FR7.2–FR7.4 (show recording state, editable transcript, nothing saved until the user confirms). The audio is discarded after transcription.

**Share to Therapist** sits at the bottom of the entry, as in the current EmpathOS design. When it is on, the saved entry is visible to the user's therapist without the journal lock. It can be turned on or off later by editing the entry.

Save stores the entry with date and time, as FR7.1 already requires, and returns to the home list.

## Differences from Apple Journal

| Area | EmpathOS (adil's design) | Apple Journal |
| --- | --- | --- |
| Lock | Separate 4–6 digit journal PIN, asked on every open, reset by email | Device passcode, Face ID or Touch ID |
| Lock location | Three-dot menu on the home screen | Three-dot menu or system Settings |
| Export | Export all, or selected entries via Select, as a folder of one PDF per entry | Export all as ZIP; per-entry or date range only through Print/PDF |
| Multi-select | Select Entries mode with bulk Delete and Export | No bulk delete; selection only inside Print |
| Search filters | Words, plus Bookmarked, Photos and Shared with Therapist filters that combine | Word, date, Bookmarked, Text Only, Photos, Audio, Places, Drawings and more |
| Font colour | Colour palette for text | Not available |
| Prompts | Gemini reads the entry's title, text and photos and asks follow-up questions; shows a message instead of a generic prompt when there is nothing to work with | Generic reflection prompts plus suggestions from photos, places and workouts; does not read the entry |
| Voice | Speech becomes text; audio discarded (FR7.2) | Audio clip kept in the entry, with a transcript |
| Toolbar | Prompt, Gallery, Camera, Voice | Gallery, Camera, Voice, Location, State of Mind, Suggestions |

### Ideas worth borrowing (optional)

These are not in adil's brief. Each is a suggestion to accept or drop.

- **Adopted:** Insights screen (in the three-dot menu) and entry title.
- **Biometric unlock on top of the PIN.** Let users open the journal with fingerprint or face once a PIN is set, with the PIN as fallback.
- **Mood check-in in the toolbar.** Apple's State of Mind button maps well to EmpathOS's emotion tracking and could feed Insights directly.
- **Sort and date search.** Search by date, and sort by written date versus edited date.

## Changes to the SRS journal section

Most of Mockup M7's requirements stay; the redesign adds new ones and rewrites the prompt and list requirements. Mockup M7 itself (Figure 2.7) needs redrawing as two screens.

| SRS item | Change |
| --- | --- |
| FR7.1 Create text entry | Keep. Add optional entry title and rich text: bold, italic, underline, strikethrough, font colour, bulleted and numbered lists. |
| FR7.2–FR7.4 Voice entry | Keep as is, including discarding audio after transcription. Voice moves to the editor's bottom toolbar. |
| FR7.5 View entries | Keep reverse-chronological list. Add title, photo thumbnail and bookmark marker on each card. |
| FR7.6 Edit entry | Keep. Reachable from long-press on an entry. Re-analysis should also cover attached photos. |
| FR7.7 Delete entry | Keep immediate deletion. Reachable from long-press, and in bulk from Select mode. |
| FR7.8–FR7.9 Offline drafts and sync | Keep. Photos attached offline also need to queue for upload. |
| FR7.10 Insights history | Keep; it now sits inside the new Insights screen. |
| FE-3 Predefined wellness prompts | Replace with Gemini-generated prompts from the entry's title, text and photos, with a one-time Gemini consent notice on first use and the two "no prompt" messages instead of a fallback prompt. |
| New | Insights screen: entries this year, current and longest streak, total words, plus FR7.10 history. |
| New | Search by words, with Bookmarked, Photos and Shared with Therapist filters that can be combined. |
| New | Long-press menu: Edit, Bookmark, Share or Unshare with Therapist, Delete. |
| New | Lock Journal with a 4–6 digit PIN asked on every open; change, turn off, reset by email. |
| New | Export all or selected entries as one folder of per-entry PDFs named by title. |
| New | Select Entries mode with bulk Delete, Export and Share to Therapist. Share to Therapist toggle at the bottom of the editor. |
| New | Attach up to 5 photos from gallery or camera, shown in a strip below the text. |
| New | Generate prompt button in the editor. |
| UI-5.1 / UI-5.4 | Update wording to name the formatting panel, toolbar, search, long-press menu and three-dot menu. |
| USE-3 (save within 3 interactions) | Still met: + then type then Save. |
| SEC-11, SEC-004 | Add the journal PIN and email reset to the security requirements. |
| Privacy (FR2.9 area) | Note that entry text and photos are sent to Gemini when Generate prompt is used. |

## Decisions

| Question | Decision |
| --- | --- |
| Forgotten PIN | Reset through the email the user logged in with |
| PIN type | 4–6 digit PIN |
| When the lock triggers | Every time the journal is opened |
| Lock scope | Whole journal, including Insights; entries shared with a therapist stay visible to them |
| Export format | One folder per export, holding one PDF per entry named after its title |
| Export naming | Untitled entries named by date and time; duplicate titles get the date and time added |
| Exported file security | None; exporting is the user's decision |
| Bookmark, edit, delete | Long-press menu on an entry |
| Share to therapist | Toggle at the bottom of each entry; Share or Unshare in the long-press menu; adaptive bulk button in Select mode; search filter |
| Photos | Up to 5 per entry, in a strip below the text area |
| Generate prompt | Sends title, text and photos to Gemini; one-time notice with Accept or Not now on first use |
| Font colour palette | About 11 font colours inspired by Apple Journal; exact values free; no dark-mode readability check |
| Deleted entries | Deleted immediately; no Recently Deleted |
| Voice audio | Discarded after transcription, as now |
| Streak | Consecutive calendar days; longest streak also recorded |

## Open questions

None at the moment. The [mockups](https://claude.ai/artifact/R6FGcfykLZQfrJDCTuDwkX) match this spec.

## Sources

- [Apple Support: Back up, export and print Journal entries](https://support.apple.com/121822)
- [iGeeksBlog: How to use the Journal app on iPhone, iPad and Mac](https://www.igeeksblog.com/how-to-use-journal-app-on-iphone/)
- [9to5Mac: iOS 18 brings much-needed features to Journal](https://9to5mac.com/2024/09/19/ios-18-brings-much-needed-features-to-journal-app/)
- [9to5Mac: Journal coming to iPad and Mac with big upgrades](https://9to5mac.com/2025/06/17/apples-journal-app-is-coming-to-ipad-and-mac-with-big-upgrades/)
- [MacStories: Apple's Journal app review](https://www.macstories.net/reviews/apples-journal-app-journaling-for-all/)
- EmpathOS SRS, Mockup M7 and Table 2.8 (FR7.1–FR7.10), FE-1 to FE-6, UI-5
