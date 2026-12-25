# Design

## Idea

A printed score names its places with boxed letters, so that a teacher can say
"from B" and everyone starts at the same bar. Resonance does the same with a
recording. The mark, a boxed letter on a stem that stands at the exact time, is
the one distinctive element. Everything else stays quiet: black, white, grey,
the system font.

## Marks

- Marks are lettered A, B, C in time order and start again at A for each
  feedback (`RehearsalLetter`, `TimelineMark.lettered`). Letters are calculated
  for display and never stored.
- Like in a score, a mark names the passage that begins with it. It is
  highlighted while that passage plays, up to the next mark.
- Selecting a mark plays from there, on the time axis and in the list.
- Marks that would cover each other move up a row (`TimelineMarkLayout`).
- The time axis shows position and length. There is no waveform, because the app
  does not calculate one. While recording, the level meter shows the real
  microphone level.

## Colour

Surfaces, text and buttons are black, white and grey. Colour carries a meaning
and always stands next to a word or a letter.

| Token (`AppTheme`) | Light | Dark | Use | Contrast on paper |
| --- | --- | --- | --- | --- |
| `paper` | `#FFFFFF` | `#000000` | Background | |
| `ground` | `#F2F2F2` | `#1A1A1A` | Selected rows | |
| `ink` | `#000000` | `#FFFFFF` | Text, main buttons | 21.0 / 21.0 |
| `soft` | `#565656` | `#ABABAB` | Secondary text | 7.3 / 9.1 |
| `edge` | `#767676` | `#8C8C8C` | Borders of fields | 4.5 / 6.2 |
| `line` | `#CFCFCF` | `#3D3D3D` | Dividers only | 1.6 / 1.9 |
| `mark` | `#0A3FD1` | `#8FB0FF` | Marks, nothing else | 7.9 / 9.8 |
| `alert` | `#C4161C` | `#FF7A73` | Recording, failure, deletion | 6.0 / 8.3 |
| `waiting` | `#8A5300` | `#FFB84D` | On its way, needs revision | 6.3 / 12.2 |
| `reviewed` | `#0B6B3A` | `#5FD08F` | Reviewed, on track | 6.6 / 10.9 |

All text colours also reach 4.5:1 on `ground`. Follow the system appearance and
never force one. The lesson camera is the exception: its surroundings are dark
in both appearances, so that the picture can be judged.

## Type

System font in the standard text styles. Screen titles are `largeTitle` or
`title2` in bold, section titles `headline`, times use tabular figures. The
recording time is the only oversized number, and it scales with Dynamic Type. No
serif, no letter-spaced capitals, no text smaller than `footnote`.

## Layout

- One main action per screen, filled, in a bar at the bottom edge (`FlowPage`).
  At accessibility text sizes the bar moves into the scrolling content.
- Sections are separated by a rule (`ruledSection`), not put into cards. No
  shadows, blur or glass. Controls have a corner radius of 8 points; marks and
  sections have square corners.
- Reading text is at most 640 points wide. Touch targets are at least 44 points.
- From 1,100 points a teacher sees list, recording and feedback side by side;
  below that, one after the other.

## States and messages

- A state is a symbol plus a word (`StatusLabel`, `FeedbackStatusLabel`).
- A message says what happened, what it means for the person's work and what to
  do (`Notice`). It appears where the problem is, not in an alert.
- The interface says nothing when everything has arrived. `TransferStatusBar`
  appears only for work that is waiting or failed, or while the device is offline.
- Before something is deleted, the question names what is lost.

## Words

Entry, recording, mark, reflection, submit, feedback, course, transfer. Not:
evidence, sync, queue, artifact, process. Buttons say what they do, and the same
action keeps its name everywhere. German addresses people with "du".

English is the source language. German is in
`Sources/Resources/Localizable.xcstrings`; `scripts/check-localizations.mjs`
fails when a text has no German version.

## Sign and name

The sign is a mark with an R, drawn on a 28 by 34 grid with square ends. One
geometry serves the app (`ResonanceMarkShape`), the app icon, the launch screen
and `demo/site/brand/mark.svg`. The name is set in the bold system font to the
right of the box. The sign is black on white or white on black, never coloured,
and appears where the product introduces itself: icon, launch, sign-in and
website. Working screens show the course name instead.

## Motion

Motion answers an action or shows a state. Nothing moves on its own, and Reduce
Motion replaces the moving level meter with a single bar.
