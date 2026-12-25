# Product

## Users

Resonance serves music students, music-teacher-education students, and their
teachers at a German university of music. Students often work in practice rooms
or school placements with unreliable connectivity. Teachers commonly review
batches of evidence at a desk on iPad with a keyboard.

## Product purpose

Resonance is an offline-first practice evidence and feedback tool. Students set
a goal, capture audio or consented teaching-lesson video, submit it privately to
a course, and receive structured timestamped feedback. Success means that every
person can tell what is stored locally, queued, uploaded, submitted, or reviewed
and can recover safely from poor connectivity or an expired session.

## Who may do what

- Students see only their own entries and change only drafts. They can take a submission back
  until it has left the device; after that it belongs to the course.
- Teachers of a course see submitted and reviewed entries, never drafts, and can
  answer an entry more than once.
- Only a teacher of the course can delete a submitted or reviewed entry. This
  removes the recording and all feedback for everyone, and the app asks first.
- Signing out keeps the entries on the device for the same person. Deleting them
  is a separate choice that names what was never sent.
- Courses and memberships are set up by the operator from a CSV file; see
  [OIDC integration](docs/SSO_BRIDGE.md).

## Product language

Keep attention on musical work and teaching reflection. Name the task, its
privacy boundary, its current state, and the next available action directly.

## Interface exclusions

Do not resemble a consumer social app, analytics dashboard, engineering console,
generic academic portal, or decorative template interface. Avoid gradients,
blurred decorative orbs, glass cards, glow, broad shadows, bounce animation,
placeholder emblems, generic templates, and card-per-section layouts.

## Design principles

1. Put evidence and the current task before decoration.
2. Make local, remote, queued, failed, and reviewed state explicit in words.
3. Treat account ownership, course role, consent, and private media as hard boundaries.
4. Make one user action produce one durable and recoverable outcome.
5. Prefer familiar adaptive platform behavior over custom interaction vocabulary.

## Accessibility and inclusion

Target WCAG 2.2 AA-equivalent native behavior and support VoiceOver, Voice
Control, Switch Control, Full Keyboard Access, Reduce Motion, Reduce
Transparency, Increase Contrast, Bold Text, and AX1 through AX5 Dynamic Type.
The interface is available in German and English and follows the device language.
German is the primary language of the intended users. The accessibility matrix
above has not been tested completely. Core student capture and recovery flows
must be validated on iPhone; the full product must be validated on iPad in
portrait, landscape, and resizable windows.
