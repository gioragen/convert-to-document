# Convert to Document

iOS share-sheet action that turns an existing photo into a scanned document, like the Files/Notes camera scanner does, then opens the Files "where to save" dialog.

## Approach

- Small iOS app exposes one Shortcuts action (App Intent): **Rectify Document**.
  - Vision `DetectDocumentSegmentationRequest` finds the page corners.
  - Core Image `CIPerspectiveCorrection` flattens the page; `CIDocumentEnhancer` cleans it up.
- A Shortcut named **Convert to Document**, shown in the share sheet:
  1. Receive Images from Share Sheet
  2. Rectify Document
  3. Make PDF
  4. Save File (Ask Where to Save)

iOS only.
