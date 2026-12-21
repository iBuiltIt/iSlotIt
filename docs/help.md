# Help and the user manual

[Mac Help](../manual/mac/index.md) and [iPhone Help](../manual/ios/index.md)
have separate chapters and illustrations. Both are available offline.

## Generate Help

A manual pass covers writing, screenshot preparation, and Help generation.
Run zero tests. File connected workflow checks with the app work they verify.

1. Read the UI and behavior code for the steps you’re documenting. Edit the
   affected chapters under `manual/mac/` or `manual/ios/`. Use the controls
   and labels for that platform. Keep chapter filenames and section targets
   stable. Use local links and put each picture in its own paragraph with
   alt text and a caption. Use the form
   `![Description](images/file.png "Caption")` and name iPhone pictures with
   the `ios-` prefix.
2. [Prepare the pictures](#prepare-screenshots) for the screens that need
   new or replacement illustrations.
3. Generate each affected edition from the workspace root.

   ```sh
   python3 tools/validate_manual.py --platform mac --bundle-resources .build/help/mac
   python3 tools/validate_manual.py --platform ios --bundle-resources .build/help/ios
   ```

The generator writes `HelpTopics.json` and the referenced PNGs. The Mac and
iPhone Xcode targets use the same generator to package their own copies
during an app build. Close a [backlog entry](#open-help-work) when
its revised text and pictures are in the generated edition.

## Prepare screenshots

Stage the requested state directly with fake data in a disposable workspace.
Use an existing build that shows the current interface. The
[Mac verification app](building.md#isolated-mac-walkthroughs) and the
[iPhone Simulator sample](building.md#islotit-for-iphone) provide isolated
workspaces. Open just the views that need pictures and leave them ready to
capture. Build a disposable app only if the capture needs changed UI.

Move the pointer out of the capture and keep the menus, headings, and
buttons the reader needs. Compare the caption and alt text with the picture.

### Mac

Capture the window or sheet without its desktop background or drop shadow.
If it has a window ID, start with:

```sh
screencapture -x -a -o -l <id> <file.png>
```

Inspect the result. If a menu or alert loses its normal colors when
captured by itself, capture it in place and mask it to its actual outline.
Leave the native edge inside the outline and set pixels outside it,
including shadow and fringe pixels, to zero alpha. An image cropped
straight through the content ends at the crop. It needs no added border.

### iPhone

Capture the Simulator screen or crop a Device Hub capture to the phone
viewport. Keep system indicators that are visible in the viewport.
If you’re illustrating a sheet on its own, remove its dimmed surround
along the sides as well as in the corners.

For a light capture that needs a mask, run the preparation tool with
separate input and output paths.

```sh
swift tools/prepare_help_phone_png.swift sheet raw.png trimmed.png
```

Use `sheet` for a light modal over a dimmed backdrop, `device` for a light
screen with a dark surround, and `screen` for a rectangular viewport that
needs rounded corners. If the tool can’t trace the actual outline, use
an editor that preserves PNG transparency.

For either app, check the staged PNG over light and dark backgrounds at
reading size. Inspect all sides for a solid border, shadow or fringe and
verify that no control is clipped. Check the alpha of pixels outside the
outline. A PNG can have an alpha channel and still have an opaque frame.

## Open Help work

Track pending chapters, wording, and pictures here. For a picture, record
the edition, chapter, image filename, and state it should show. Remove the
entry after the revised material is in the generated edition.

### iSlotIt rename

After the owner reviews the builds, update both manuals in a separate
pass. Use **iSlotIt™** on the two index headings and **iSlotIt** in the
chapters, captions, alt text and UI labels. Check links to renamed headings,
including the restore instructions.

Review the pictures below and recapture each affected view in the same
state with the new name. Check the remaining pictures visually for missed
references. Keep filenames stable. The README shares `client-history.png`.

#### Mac

- `practice-setup.md` Show iSlotIt Settings above sync and pricing.
  `mac-practice-sync-settings.png`, `pricing-setup.png`.
- `add-client-book-visit.md` Show the new window title behind the new client form.
  `mac-new-client.png`.
- `purchases.md` Update the title bar and the purchase review questions.
  `mac-held-prepaid-visit.png`, `mac-purchase-conflict.png`,
  `mac-purchase-price-conflict.png`,
  `mac-purchase-shape-discount-conflict.png`,
  `mac-purchase-transfer-history.png`, `mac-released-assignment-charge.png`.
- `day-calendar.md` Show the new window title and booking conflict message.
  `calendar-move.png`, `calendar-week.png`, `calendar-year.png`,
  `mac-blackout-lock-resumed.png`, `mac-booking-conflict.png`,
  `mac-paused-blackout.png`, `mac-remove-week-visit.png`,
  `mac-sync-issues.png`.
- `attendance.md` Show the new window title behind Attendees.
  `mac-attendees-correction.png`.
- `groups.md` Use the new name in the disband, name and roster questions.
  `mac-disband-assignment-hold.png`, `mac-disband-cutoff-conflict.png`,
  `mac-disband-unassigned-review.png`, `mac-group-disband-conflict.png`,
  `mac-group-metadata-conflict.png`, `mac-group-roster-conflict.png`.
- `client-history.md` Show the new window title and profile review questions.
  `client-history.png`, `mac-client-profile-dates.png`,
  `mac-clients-needs-attention.png`, `mac-profile-conflict.png`,
  `mac-profile-reference-conflict.png`.
- `overview.md` Show the new title on each Overview screen.
  `mac-overview-payments-off.png`, `overview-live.png`, `overview-month.png`.
- `backup.md` Update recovery, the example backup filename, replacement text and Settings title.
  `mac-recovery.png`, `mac-shared-restore-preview.png`,
  `mac-start-over-settings.png`.

#### iPhone

- `practice-setup.md` Show Set Up iSlotIt, the sync hold and About iSlotIt.
  `ios-attendance-sync-hold.png`, `ios-practice-setup.png`.
- `purchases.md` Show the renamed app in the purchase question.
  `ios-purchase-conflict.png`.
- `groups.md` Use the new name in disband, length, name and roster questions.
  `ios-disband-assignment-hold.png`, `ios-disband-cutoff-conflict.png`,
  `ios-disband-unassigned-review.png`, `ios-group-disband-conflict.png`,
  `ios-group-length-conflict.png`, `ios-group-metadata-conflict.png`,
  `ios-group-roster-conflict.png`.
- `client-history.md` Check the system return link and the profile review questions at both text sizes.
  `ios-clients-needs-attention.png`, `ios-profile-active-dates-conflict.png`,
  `ios-profile-conflict-large-text.png`, `ios-profile-conflict.png`.
- `backup.md` Update the backup button, Files preview and recovery heading.
  `ios-backup-restore.png`, `ios-files-restore-preview.png`,
  `ios-recovery.png`.
