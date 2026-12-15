# Document close and termination safety

The autosave coordinator reports whether the latest snapshot reached the
document package, only the recovery journal, or neither. Repeated failures
return the same failure status even when duplicate error alerts are suppressed.
Recovery persistence alone does not authorize deleting the journal.

Closing a document and quitting the application use the same confirmation:

- If the latest document package write succeeds, closing can proceed.
- Otherwise, offer Save, Don't Save, and Cancel.
- Save completes only after writing the package. Cancelling its destination
  panel or a failed write leaves the document open.
- Don't Save explicitly authorizes discarding recovery data. It cancels the
  pending autosave without writing that discarded snapshot again.
- Cancel keeps the window open. Cancelling application termination also resets
  earlier discard decisions in other windows.

If a window closes without confirmation or a subsequent write fails, recovery
data is retained unless the user explicitly chose to discard. Recovery cleanup
errors remain available in Console's `Recovery` category, with details private.

## Evidence — 2026-12-14

- Twelve DocumentIO tests pass, including a blocked package destination with a
  readable recovery journal, total write failure, repeated failure results,
  silent close checks followed by error reporting, saved package verification,
  and existing autosave/recovery/round-trip tests.
- `larkdraw-close-safety.xcarchive` builds, contains an arm64 executable, and
  passes `codesign --verify --deep --strict`.
- In the Archive application UI, a new unnamed document presents the Save /
  Don't Save / Cancel alert on close; Cancel returns to its editor window.
- The test application was exited; the final app inventory showed no running
  larkdraw process. Existing recent-document entries were not modified.

The UI automation connection intermittently lost its active app binding across
calls. The cancellation path was observed in one continuous interaction;
this does not establish the other UI paths. Still required: real save-panel
confirmation and cancellation, failing destination, multiple-window quit with a
later cancellation, explicit discard, and crash/relaunch recovery in a sandboxed
installation. Automated storage tests do not substitute for these UI checks.
