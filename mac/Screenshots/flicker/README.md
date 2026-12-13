# Live GUI shield stability

These captures use the real on-screen helper on a Mac with two displays, using Show shield in the
actual Simulator window. They are not offscreen SwiftUI renders. The baseline was built from
PR #25 commit c0eb43f, and the fixed build contains the persistent-panel change.

## Cause

ShieldController used JSONEncoder bytes as an equality test for SessionState. JSON object key
order is unspecified: 100 encodings of one immutable state produced five different byte sequences.
A false state difference called hide(), removed every panel, recreated them and activated the helper.
The 250 ms simulation tick and activation feedback could repeat this teardown even while locked.

## Before

The initial reproduction changed shield IDs 24544/24545 → 24546/24547 → 24548/24549 in about half a
second. A second baseline recording is in before-window-ids.txt: 70 active samples contained three
distinct window sets, including four overlapping panels during replacement (24607/24608 and
24609/24610). One attempted window-only capture failed because its target window disappeared.

![Baseline first frame](before-frame-0.png)
![Baseline second frame](before-frame-1.png)
![Baseline later frame](before-frame-3.png)

## After

The fixed live run has 52 active samples containing exactly one window pair, 24593/24594, with no
replacement or disappearance. Sampling was nominally every 100 ms; saving the first four window-only
frames briefly paused the sampler. All four frame captures succeeded. Only the helper panels were
captured, to avoid including private content from apps underneath.

![Fixed first frame](after-frame-0.png)
![Fixed second frame](after-frame-1.png)
![Fixed third frame](after-frame-2.png)
![Fixed fourth frame](after-frame-3.png)

## Regression coverage

- mac/test.sh: 73 checks, including 100 unchanged activation events → one show, zero hides,
  one app-hide request, own/allowed activations, content-only changes, unlock and explicit dismissal.
- mac/test-shield.sh: actual native window IDs stay the same across 100 unchanged presentations,
  20 content changes and repeated hide/show on both connected displays. This test fails against
  the baseline controller and passes against the fixed controller.

Panel level and collectionBehavior are set once on creation, with hidesOnDeactivate=false.
Content changes replace only the hosting view's root value; resizing changes only panel frames.
Unchanged presentations do not activate, order, hide or recreate any window. Activation bursts
are coalesced for 150 ms, and a blocked app is hidden once per observed activation attempt.
