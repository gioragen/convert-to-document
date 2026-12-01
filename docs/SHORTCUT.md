# Optional: use Rectify Document in Shortcuts

**You don't need this to convert photos.** The app installs a share-sheet action: select photos → **Share** → **Convert to Document** → pick a folder. See the [README](../README.md#how-it-works-for-you).

The app also provides a Shortcuts action, **Rectify Document**: images in, flattened and cleaned-up page images (JPEG) out. Use it when you want automation or extra steps, such as a different file name, or saving to the same folder every time without being asked. One example:

```
Receive Images from Share Sheet
        ↓
Rectify Document          ← this app
        ↓
Make PDF
        ↓
Save File  (Ask Where to Save: on)
```

> Before you start: install the app (see [README](../README.md#build-and-install)) and open it once. The action is registered when the app is installed, but opening it once makes sure Shortcuts has indexed it.

## Steps

Written against iOS 18 Shortcuts. Exact labels can shift slightly between iOS versions; the actions and options are the same.

1. **Create the shortcut**
   Open **Shortcuts** → **Shortcuts** tab → **+** (top right).
   Tap the title at the top (**New Shortcut**) → **Rename** → pick a name that differs from the built-in action, e.g. `Scan to PDF`.
   *(Optional: tap the title again → **Choose Icon** → pick the document glyph.)*

2. **Show it in the share sheet**
   Tap the **ⓘ** button at the bottom of the editor → **Details** → turn on **Show in Share Sheet** → **Done**.
   A block appears at the top of the shortcut: **Receive _Any_ input from _Share Sheet_**.

3. **Accept images only**
   In that block, tap **Any** → **Clear** → select **Images** → **Done**.
   The block now reads **Receive _Images_ from _Share Sheet_**.
   *(Optional: tap **If there's no input: Continue** → **Ask For** → **Photos**, so you can also run the shortcut from the Shortcuts app and pick photos there.)*

4. **Add Rectify Document**
   Tap the search field at the bottom (**Search Actions**) → type `Rectify` → tap **Rectify Document** (listed under *Convert to Document*).
   It should read **Rectify _Shortcut Input_**. If it shows **Images** in blue instead, tap it → **Select Variable** → **Shortcut Input**.

5. **Add Make PDF**
   Search `Make PDF` → tap it. Its input is filled in automatically with the output of **Rectify Document** (shown as a blue variable). If it isn't, tap the input → **Select Variable** → pick the Rectify Document output.
   Each photo becomes one page, in the order you selected them.
   *(Tap the ▸ chevron if you want **Include Margin** — off gives edge-to-edge pages, which matches the camera scanner.)*

6. **Add Save File**
   Search `Save File` → tap it. It should read **Save _PDF_**.
   Tap the ▸ chevron and make sure **Ask Where to Save** is **on**. That is what brings up the Files location picker.

7. Tap **Done**.

## Use it

1. In **Photos** (or Files), select one or more photos of documents.
2. **Share** → scroll the action list → your shortcut's name.
   *(Not listed? At the bottom of the share sheet tap **Edit Actions…** and add it to Favorites.)*
3. The first run asks for permission to share the photos with the shortcut — allow it.
4. Pick a folder in the Files sheet → **Save** (or **Open**, depending on iOS version).

Photos where no page is found go into the PDF unchanged, so a batch never fails because of one bad shot.

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| **Rectify Document** isn't in the action search | Open the app once, then reopen Shortcuts. If it still doesn't appear, delete and reinstall the app. |
| Shortcut worked last week, now fails or the app won't open | Free Apple ID signing expires after 7 days. Re-run the app from Xcode to re-sign it (the shortcut itself keeps working afterwards). |
| Page edges are wrong or the photo comes back unchanged | Open the app → **Try it on a photo** with the same image to see what was detected. Photos with strong glare, a page that fills the whole frame, or a page on a same-colour surface are the usual culprits. There is no manual corner adjustment in v1. |
| Output looks different from the Notes/Files scanner | Expected: Apple's scanner uses private filters. This app uses the public `CIDocumentEnhancer`, which is close but not identical. |
