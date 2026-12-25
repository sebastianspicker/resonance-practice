"use strict";

const course = "Piano Studio I";
const student = "Lea Sommer";
const teacher = "Anna Berg";

const verdicts = {
  accepted: { label: "On track", icon: "checkFilled", tone: "ok" },
  needsRevision: { label: "Needs revision", icon: "again", tone: "wait" },
  nextGoal: { label: "Next goal", icon: "forward", tone: "" },
};

function freshState() {
  return {
    role: "student",
    view: "list",
    online: false,
    filter: "review",
    selected: { student: "lea-debussy", teacher: "lea-chopin" },
    creating: null,
    sent: null,
    error: null,
    entries: [
      {
        id: "lea-octaves",
        student,
        title: "Octaves with a loose wrist",
        listDate: "Today, 12:30",
        date: "Wednesday 23 December, 12:30",
        status: "draft",
        recording: { length: 33, transfer: "failed" },
        reflection: "Still experimenting with fingering.",
        minutes: 6,
        tags: "warmup, octaves",
      },
      {
        id: "lea-theme",
        student,
        title: "Bring out the theme in the alto, bars 17 to 24",
        listDate: "Yesterday",
        date: "Tuesday 22 December, 17:10",
        status: "draft",
        submitQueued: true,
        recording: { length: 132, transfer: "waiting" },
        reflection: "My left hand speeds up as soon as the theme enters on the right.",
        minutes: 20,
        tags: "bach, fugue",
      },
      {
        id: "lea-chopin",
        student,
        title: "Legato in the transitions, Chopin op. 9",
        listDate: "20 Dec",
        date: "Sunday 20 December, 09:15",
        status: "submitted",
        recording: { length: 65, transfer: "done" },
        reflection: "Transitions still rush before the cadence.",
        minutes: 15,
        tags: "legato, chopin",
        draft: {
          verdict: "nextGoal",
          text: "The line is much calmer now. Next goal: keep the pedal clean before you raise the tempo.",
          marks: [
            { id: "chopin-18", seconds: 18, note: "The left hand covers the melody here." },
            { id: "chopin-42", seconds: 42, note: "Release the pedal before the new harmony." },
          ],
        },
      },
      {
        id: "lea-debussy",
        student,
        title: "Shape the phrases, Debussy prelude",
        listDate: "18 Dec",
        date: "Friday 18 December, 07:30",
        status: "reviewed",
        recording: { length: 132, transfer: "done" },
        reflection: "I want a wider range between soft and loud.",
        minutes: 14,
        tags: "debussy, phrasing",
        feedback: {
          verdict: "nextGoal",
          date: "19 December 2026",
          text: "The colours are lovely. Next goal: slower transitions before you go to full tempo.",
          marks: [
            { id: "debussy-12", seconds: 12, note: "Beautiful entry, the top voice carries." },
            { id: "debussy-42", seconds: 42, note: "The left hand hurries here. Play bar 19 once with the bass alone." },
            { id: "debussy-94", seconds: 94, note: "Leave more air before the cadence." },
          ],
        },
      },
      {
        id: "lea-scales",
        student,
        title: "Scales in thirds",
        listDate: "17 Dec",
        date: "Thursday 17 December, 16:00",
        status: "draft",
        recording: null,
        reflection: "",
        minutes: 10,
        tags: "scales",
      },
      {
        id: "noah-bach",
        student: "Noah Keller",
        title: "Hold the tempo in the Bach invention, hands together",
        listDate: "21 Dec",
        date: "Monday 21 December, 11:00",
        status: "submitted",
        recording: { length: 58, transfer: "done" },
        reflection: "I drift without the metronome.",
        minutes: 12,
        tags: "bach, tempo",
      },
    ].map((entry) => ({ step: "reflect", position: 0, submitQueued: false, ...entry })),
  };
}

let state = freshState();
let playing = null;
let playbackTimer;
let recording = null;
let recordingTimer;
let panel = null;

const app = document.querySelector("#app");
const listPane = document.querySelector("#list-pane");
const detailPane = document.querySelector("#detail-pane");
const demoStatus = document.querySelector("#demo-status");
const narrow = globalThis.matchMedia("(max-width: 759px)");

function element(name, { attributes = {}, className, text } = {}, ...children) {
  const node = document.createElement(name);
  if (className) {
    node.className = className;
  }
  if (text !== undefined) {
    node.textContent = text;
  }
  for (const [attribute, value] of Object.entries(attributes)) {
    node.setAttribute(attribute, value);
  }
  return append(node, ...children);
}

function append(parent, ...children) {
  parent.append(...children.filter(Boolean));
  return parent;
}

const iconPaths = {
  pencil: "M2.5 13.5l.7-3L11 2.7l2.3 2.3-7.8 7.8z",
  device: "M4 1.5h8v13H4zM7 12.3h2",
  clock: "M8 1.6a6.4 6.4 0 1 0 0 12.8a6.4 6.4 0 1 0 0-12.8M8 4.4V8l2.4 1.6",
  check: "M8 1.6a6.4 6.4 0 1 0 0 12.8a6.4 6.4 0 1 0 0-12.8M5 8.2l2.1 2.1 3.9-4.3",
  again: "M3 8a5 5 0 1 0 1.6-3.7M4.3 1.6v3h3",
  forward: "M8 1.6a6.4 6.4 0 1 0 0 12.8a6.4 6.4 0 1 0 0-12.8M4.8 8h6M8.4 5.4L11 8l-2.6 2.6",
  offline: "M2 6.2a9 9 0 0 1 12 0M4.3 8.9a5.6 5.6 0 0 1 7.4 0M8 12v.4M2.5 1.5l11 13",
  online: "M2 6.2a9 9 0 0 1 12 0M4.3 8.9a5.6 5.6 0 0 1 7.4 0M8 12v.4",
  // Filled symbols: the second path is drawn in the page colour.
  circle: "M8 1.6a6.4 6.4 0 1 0 0 12.8a6.4 6.4 0 1 0 0-12.8",
  dot: ["M8 1.6a6.4 6.4 0 1 0 0 12.8a6.4 6.4 0 1 0 0-12.8"],
  checkFilled: ["M8 .8a7.2 7.2 0 1 0 0 14.4A7.2 7.2 0 1 0 8 .8", "M4.8 8.2L7 10.5l4.2-4.6"],
  warning: ["M8 1l7.6 13.4H.4z", "M8 5.6v4.2M8 11v1.6"],
  play: ["M4 1.6L14.4 8 4 14.4z"],
  pause: ["M3.5 2h3v12h-3zM9.5 2h3v12h-3z"],
};

function icon(name) {
  const namespace = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(namespace, "svg");
  svg.setAttribute("viewBox", "0 0 16 16");
  svg.setAttribute("aria-hidden", "true");
  const paths = [iconPaths[name]].flat();
  const filled = Array.isArray(iconPaths[name]);
  paths.forEach((data, index) => {
    const path = document.createElementNS(namespace, "path");
    path.setAttribute("d", data);
    path.setAttribute("stroke-width", "1.7");
    path.setAttribute("fill", filled && index === 0 ? "currentColor" : "none");
    path.setAttribute("stroke", filled && index === 0 ? "none" : filled ? "var(--paper)" : "currentColor");
    svg.append(path);
  });
  return svg;
}

// Every control carries a key, so that focus can return to it after the page is rebuilt.
function button(key, className, text, attributes = {}, action = null) {
  const node = element("button", { className, attributes: { type: "button", "data-key": key, ...attributes } });
  if (text) {
    node.append(document.createTextNode(text));
  }
  if (action) {
    node.addEventListener("click", action);
  }
  return node;
}

function simulationTag() {
  return element("span", { className: "simulation-tag", text: "Simulated" });
}

function commandButton(key, text, action, className = "button") {
  const node = button(key, className, text, {}, action);
  node.append(simulationTag());
  return node;
}

function heading(level, text, className, key) {
  const attributes = key ? { tabindex: "-1", "data-key": key } : {};
  return element(level, { className, text, attributes });
}

function announce(message) {
  demoStatus.textContent = "";
  globalThis.requestAnimationFrame(() => {
    demoStatus.textContent = message;
  });
}

function formatTime(seconds) {
  const whole = Math.max(0, Math.floor(seconds));
  return `${Math.floor(whole / 60)}:${String(whole % 60).padStart(2, "0")}`;
}

function statusLabel(text, symbol, tone, className = "") {
  return element("span", { className: `status ${tone} ${className}`.trim() }, icon(symbol), element("span", { text }));
}

function entryStatus(entry) {
  if (entry.status === "reviewed") {
    return statusLabel("Feedback received", "checkFilled", "ok");
  }
  if (entry.status === "submitted") {
    return statusLabel("Submitted", "check", "");
  }
  if (entry.recording?.transfer === "failed") {
    return statusLabel("Not sent", "warning", "alert");
  }
  if (entry.submitQueued) {
    return statusLabel("Waiting to send", "clock", "wait");
  }
  return entry.recording?.transfer === "done"
    ? statusLabel("Draft", "pencil", "soft")
    : statusLabel("Draft on this device", "device", "soft");
}

function transferStatus(transfer) {
  return {
    waiting: statusLabel("Waiting to send", "clock", "wait"),
    failed: statusLabel("Not sent", "warning", "alert"),
    done: statusLabel("Transferred", "check", "soft"),
  }[transfer];
}

function markBox(letter, compact = false) {
  return element("span", {
    className: compact ? "mark compact" : "mark",
    text: letter,
    attributes: { "aria-hidden": "true" },
  });
}

// Letters follow time order, as rehearsal marks do.
function lettered(marks) {
  return [...marks]
    .sort((a, b) => a.seconds - b.seconds)
    .map((mark, index) => Object.assign(mark, { letter: String.fromCharCode(65 + (index % 26)) }));
}

function notice(title, message, action) {
  return element(
    "div",
    { className: "notice" },
    element("p", { className: "notice-title" }, icon("warning"), element("span", { text: title })),
    element("p", { className: "sub", text: message }),
    action,
  );
}

function findEntry(id) {
  return state.entries.find((entry) => entry.id === id);
}

function journalEntries() {
  return state.entries.filter((entry) => entry.student === student);
}

// Teachers see nothing until a student has submitted it.
function queueEntries(filter = state.filter) {
  const status = filter === "reviewed" ? "reviewed" : "submitted";
  return state.entries.filter((entry) => entry.status === status);
}

// Playback

function stopPlayback() {
  globalThis.clearInterval(playbackTimer);
  playing = null;
  panel?.update();
}

function playFrom(entry, seconds) {
  stopPlayback();
  entry.position = seconds >= entry.recording.length ? 0 : seconds;
  playing = entry.id;
  playbackTimer = globalThis.setInterval(() => {
    entry.position = Math.min(entry.recording.length, entry.position + 1);
    if (entry.position >= entry.recording.length) {
      stopPlayback();
      announce("Simulated playback ended.");
    }
    panel?.update();
  }, 1000);
  panel?.update();
}

function currentMark(entry, marks) {
  if (playing !== entry.id && entry.position === 0) {
    return null;
  }
  return marks.findLast((mark) => mark.seconds <= entry.position) ?? null;
}

function playMark(entry, mark) {
  playFrom(entry, mark.seconds);
  const note = (mark.note || "no note").replace(/[.!?]+$/, "");
  announce(`Mark ${mark.letter} at ${formatTime(mark.seconds)}: ${note}. Simulated playback from here.`);
}

// Time axis, marks, play button and time. The same for students and teachers.
function recordingPanel(entry, marks, extra) {
  const { length } = entry.recording;
  const axis = element("div", { className: "axis" });
  const played = element("span", { className: "played" });
  const head = element("span", { className: "head" });
  const scrubber = element("input", {
    className: "scrubber",
    attributes: {
      type: "range",
      min: "0",
      max: String(length),
      step: "1",
      "aria-label": "Position in the recording",
      "data-key": "position",
    },
  });
  scrubber.addEventListener("input", () => {
    entry.position = Number(scrubber.value);
    panel.update();
  });
  append(axis, element("span", { className: "rail" }), played, head, scrubber);
  const pins = marks.map((mark) => {
    const pin = button(
      `pin-${mark.id}`,
      "axis-mark",
      "",
      { "aria-label": `Mark ${mark.letter} at ${formatTime(mark.seconds)}`, "data-mark": mark.id },
      () => playMark(entry, mark),
    );
    pin.append(markBox(mark.letter));
    axis.append(pin);
    return pin;
  });

  const play = button("play", "play", "", {}, () => {
    if (playing === entry.id) {
      stopPlayback();
      announce("Simulated playback paused.");
    } else {
      playFrom(entry, entry.position);
      announce("Simulated playback started. No sound is played.");
    }
  });
  const position = element("span", { className: "position tabular" });
  const node = element(
    "div",
    {},
    axis,
    element(
      "div",
      { className: "ticks", attributes: { "aria-hidden": "true" } },
      element("span", { text: "0:00" }),
      element("span", { text: formatTime(length / 2) }),
      element("span", { text: formatTime(length) }),
    ),
    element(
      "div",
      { className: "play-line" },
      play,
      position,
      element("span", { className: "sub tabular", text: `of ${formatTime(length)}` }),
      extra,
    ),
  );

  // Marks that would overlap go one row up, so each keeps a target of its own.
  const layout = () => {
    const width = axis.clientWidth;
    const rows = [];
    marks.forEach((mark, index) => {
      const x = (mark.seconds / length) * width;
      const opensLeft = x + 44 > width;
      const left = opensLeft ? x - 44 : x;
      let row = rows.findIndex((end) => end <= left);
      if (row < 0) {
        row = rows.length;
      }
      rows[row] = left + 44;
      const pin = pins[index];
      pin.classList.toggle("opens-left", opensLeft);
      pin.style.left = `${left}px`;
      pin.style.bottom = `${36 + row * 46}px`;
      pin.style.setProperty("--stem", `${16 + row * 46}px`);
    });
    axis.style.height = marks.length ? `${36 + rows.length * 46}px` : "44px";
  };

  const update = () => {
    const percent = `${(entry.position / length) * 100}%`;
    played.style.width = percent;
    head.style.left = percent;
    scrubber.value = String(entry.position);
    scrubber.setAttribute("aria-valuetext", `${formatTime(entry.position)} of ${formatTime(length)}`);
    position.textContent = formatTime(entry.position);
    const isPlaying = playing === entry.id;
    play.replaceChildren(icon(isPlaying ? "pause" : "play"));
    play.setAttribute("aria-label", isPlaying ? "Pause" : "Play");
    const current = currentMark(entry, marks)?.id;
    detailPane.querySelectorAll("[data-mark]").forEach((control) => {
      control.setAttribute("aria-pressed", String(control.dataset.mark === current));
    });
    detailPane.querySelectorAll("[data-note]").forEach((row) => {
      row.classList.toggle("is-current", row.dataset.note === current);
    });
  };

  panel = { layout, update };
  return node;
}

function markList(entry, marks) {
  const list = element("ul", { className: "notes" });
  for (const mark of marks) {
    const note = button(
      `note-${mark.id}`,
      "note",
      "",
      { "data-mark": mark.id },
      () => playMark(entry, mark),
    );
    append(
      note,
      markBox(mark.letter),
      element("span", { className: "foot tabular", text: formatTime(mark.seconds) }),
      element("span", { text: mark.note }),
    );
    note.setAttribute("aria-label", `Mark ${mark.letter} at ${formatTime(mark.seconds)}: ${mark.note}`);
    list.append(element("li", {}, note));
  }
  return list;
}

function feedbackSection(entry) {
  const { feedback } = entry;
  const verdict = verdicts[feedback.verdict];
  return element(
    "section",
    { className: "ruled" },
    element(
      "div",
      { className: "stack" },
      element("h3", { text: teacher }),
      element("p", { className: "foot", text: feedback.date }),
      statusLabel(verdict.label, verdict.icon, verdict.tone),
    ),
    element("p", { text: feedback.text }),
    markList(entry, lettered(feedback.marks)),
  );
}

function reflectionSection(title, entry) {
  return entry.reflection
    ? element("section", { className: "ruled" }, element("h3", { text: title }), element("p", { text: entry.reflection }))
    : null;
}

function goalAndDate(entry) {
  return element(
    "div",
    { className: "stack" },
    heading("h2", entry.title, "", "detail-heading"),
    element("p", { className: "sub", text: entry.date }),
  );
}

function entryFacts(entry) {
  const fact = (term, value) => element("div", {}, element("dt", { text: term }), element("dd", { text: value }));
  return element(
    "dl",
    { className: "ruled facts" },
    fact("Practice time", `${entry.minutes} minutes`),
    entry.tags ? fact("Tags", entry.tags) : null,
  );
}

// Student

function retryTransfer(entry, focusKey) {
  entry.recording.transfer = state.online ? "done" : "waiting";
  state.error = null;
  render(focusKey);
  announce(state.online ? "Recording transferred. No request was sent." : "Recording is waiting to send.");
}

function toggleConnection() {
  state.online = !state.online;
  if (state.online) {
    for (const entry of journalEntries()) {
      if (entry.recording?.transfer === "waiting") {
        entry.recording.transfer = "done";
      }
      if (entry.submitQueued) {
        entry.submitQueued = false;
        entry.status = "submitted";
      }
    }
  }
  render();
  announce(state.online ? "Online. What was waiting is sent. No request was made." : "Offline.");
}

function openEntry(id) {
  leaveEntry();
  state.selected[state.role] = id;
  state.view = "entry";
  render();
}

// What happens when the person moves away from the open entry.
function leaveEntry() {
  if (recording) {
    finishRecording();
  }
  stopPlayback();
  state.creating = null;
  state.sent = null;
  state.error = null;
}

function closeEntry() {
  const id = state.selected[state.role];
  leaveEntry();
  state.view = "list";
  render(`row-${id}`);
}

function journalRow(entry) {
  const current = !state.creating && entry.id === state.selected.student;
  const row = button(`row-${entry.id}`, "row", "", current ? { "aria-current": "true" } : {}, () => openEntry(entry.id));
  let trailing = null;
  if (entry.feedback) {
    const marks = lettered(entry.feedback.marks);
    trailing = element(
      "span",
      { className: "row-marks" },
      ...marks.map((mark) => markBox(mark.letter, true)),
      element("span", { className: "visually-hidden", text: `${marks.length} marks` }),
    );
  } else if (entry.recording) {
    trailing = element("span", { className: "sub tabular", text: formatTime(entry.recording.length) });
  }
  return append(
    row,
    element(
      "span",
      { className: "row-line" },
      element("span", { className: "row-title", text: entry.title }),
      element("span", { className: "sub tabular", text: entry.listDate }),
    ),
    element("span", { className: "row-line" }, entryStatus(entry), trailing),
  );
}

function renderJournal() {
  listPane.append(element("div", { className: "pane-head" }, heading("h2", course, "", "list-heading")));
  const failed = journalEntries().filter((entry) => entry.recording?.transfer === "failed");
  if (failed.length) {
    listPane.append(
      notice(
        `${failed.length} ${failed.length === 1 ? "recording" : "recordings"} not sent`,
        "The server could not be reached. Everything is saved on this device.",
        commandButton("retry-list", "Try again", () => retryTransfer(failed[0], "list-heading"), "button small"),
      ),
    );
  }
  listPane.append(
    element("ul", { className: "rows" }, ...journalEntries().map((entry) => element("li", {}, journalRow(entry)))),
    element(
      "div",
      { className: "list-foot" },
      state.online
        ? statusLabel("Lea's iPhone is online", "online", "soft")
        : statusLabel("Lea's iPhone is offline", "offline", "soft"),
      commandButton("connection", state.online ? "Go offline" : "Go online", toggleConnection, "button line small"),
      button("new-entry", "button", "New entry", {}, () => {
        leaveEntry();
        state.creating = { goal: "" };
        state.view = "entry";
        render("detail-heading");
      }),
    ),
  );
}

function stepBar(current) {
  return element(
    "ol",
    { className: "steps", attributes: { "aria-label": "Steps" } },
    ...["Goal", "Recording", "Submission"].map((title, index) =>
      element("li", {
        text: title,
        className: index < current ? "done" : "",
        attributes: index === current ? { "aria-current": "step" } : {},
      }),
    ),
  );
}

function backButton(label) {
  return button("back", "back narrow-only", `‹ ${label}`, {}, closeEntry);
}

function errorText(id) {
  return state.error ? element("p", { className: "error", text: state.error, attributes: { id } }) : null;
}

/** Links the field that the error is about with its text. */
function invalidFor(key) {
  return state.error && state.errorKey === key ? { "aria-invalid": "true", "aria-describedby": "send-error" } : {};
}

function showError(message, key) {
  state.error = message;
  state.errorKey = key;
  render(key);
  announce(message);
}

function renderNewEntry(page) {
  const goal = element("textarea", {
    className: "field",
    attributes: {
      "data-key": "goal",
      "aria-labelledby": "goal-title",
      maxlength: "500",
      ...(state.error ? { "aria-invalid": "true", "aria-describedby": "goal-error" } : {}),
    },
  });
  goal.value = state.creating.goal;
  goal.addEventListener("input", () => {
    state.creating.goal = goal.value;
  });
  const title = heading("h2", "What are you practising?", "title-large", "detail-heading");
  title.id = "goal-title";

  const create = () => {
    const text = state.creating.goal.trim();
    if (!text) {
      showError("Add a practice goal before saving.", "goal");
      return;
    }
    const entry = {
      id: `lea-new-${state.entries.length}`,
      student,
      title: text,
      listDate: "Today",
      date: "Today",
      status: "draft",
      step: "reflect",
      position: 0,
      submitQueued: false,
      recording: null,
      reflection: "",
      minutes: 1,
      tags: "",
    };
    state.entries.unshift(entry);
    state.creating = null;
    state.error = null;
    state.selected.student = entry.id;
    render("detail-heading");
    announce("Draft saved. Ready to record.");
  };

  append(
    page,
    stepBar(0),
    title,
    goal,
    errorText("goal-error"),
    element(
      "div",
      { className: "actions" },
      button("create", "button", "Prepare recording", {}, create),
      button("cancel", "button line", "Cancel", {}, closeEntry),
      element("p", { className: "foot", text: "Only you can see it until you submit." }),
    ),
  );
}

function finishRecording() {
  globalThis.clearInterval(recordingTimer);
  const { entry, seconds } = recording;
  recording = null;
  entry.recording = { length: Math.max(1, seconds), transfer: state.online ? "done" : "waiting" };
  entry.position = 0;
  entry.step = "reflect";
}

function renderRecord(page, entry) {
  const active = recording?.entry === entry;
  const time = element("p", { className: "recording-time", text: formatTime(active ? recording.seconds : 0) });
  if (active) {
    recording.time = time;
  }
  const toggle = commandButton("record", active ? "Stop and save" : "Start recording", () => {
    if (recording?.entry === entry) {
      finishRecording();
      render("detail-heading");
      announce("Simulated recording saved.");
      return;
    }
    stopPlayback();
    recording = { entry, seconds: 0 };
    recordingTimer = globalThis.setInterval(() => {
      recording.seconds += 1;
      recording.time.textContent = formatTime(recording.seconds);
    }, 1000);
    render();
    announce("Simulated recording started. No microphone is used.");
  });
  toggle.prepend(element("span", { className: active ? "record-square" : "record-dot", attributes: { "aria-hidden": "true" } }));

  append(
    page,
    stepBar(1),
    element(
      "div",
      { className: "stack" },
      element("p", { className: "sub", text: "Your goal" }),
      heading("h2", entry.title, "", "detail-heading"),
    ),
    element(
      "div",
      { className: "stack" },
      active
        ? statusLabel("Recording now", "dot", "alert", "large")
        : statusLabel("Ready to record", "circle", "soft", "large"),
      time,
      element("p", { className: "foot", text: "No microphone is used here. The timer is simulated." }),
    ),
    element(
      "div",
      { className: "actions" },
      toggle,
      element("p", {
        className: "foot",
        text: "Saved on this device, even without a connection. Only you can see it until you submit.",
      }),
    ),
  );
}

function studentRecording(entry) {
  const failed = entry.recording.transfer === "failed";
  return element(
    "section",
    { className: "ruled" },
    element(
      "div",
      { className: "row-line" },
      element("h3", { text: "Recording" }),
      entry.status === "draft" ? transferStatus(entry.recording.transfer) : null,
    ),
    recordingPanel(entry, entry.feedback ? lettered(entry.feedback.marks) : []),
    failed
      ? notice(
          "Recording not sent",
          "The server could not be reached. Everything is saved on this device.",
          commandButton("retry", "Try again", () => retryTransfer(entry), "button small"),
        )
      : null,
  );
}

function setStep(entry, step) {
  entry.step = step;
  state.error = null;
  render("detail-heading");
}

function keepAsDraft(entry) {
  entry.step = "reflect";
  state.error = null;
  if (narrow.matches) {
    closeEntry();
  } else {
    render();
  }
  announce("Saved as a draft.");
}

function renderReflect(page, entry) {
  const field = element("textarea", {
    className: "field",
    attributes: {
      "data-key": "reflection",
      "aria-label": "Your reflection, optional",
      placeholder: "Optional",
      maxlength: "10000",
    },
  });
  field.value = entry.reflection;
  field.addEventListener("input", () => {
    entry.reflection = field.value;
  });
  append(
    page,
    stepBar(1),
    goalAndDate(entry),
    studentRecording(entry),
    element("div", { className: "stack" }, element("h3", { text: "What did you notice?" }), field),
    entryFacts(entry),
    element(
      "div",
      { className: "actions" },
      button("continue", "button", "Continue to submission", {}, () => setStep(entry, "check")),
      button("keep", "button line", "Keep as draft", {}, () => keepAsDraft(entry)),
    ),
  );
}

function submitEntry(entry) {
  if (entry.recording.transfer === "failed") {
    showError("One recording could not be sent. Try it again before submitting.", "submit");
    return;
  }
  state.error = null;
  if (state.online) {
    entry.status = "submitted";
    entry.recording.transfer = "done";
  } else {
    entry.submitQueued = true;
  }
  render("detail-heading");
  announce(state.online ? "Submitted. No request was sent." : "Waiting for a connection.");
}

function renderCheck(page, entry) {
  page.replaceChildren();
  append(
    page,
    stepBar(2),
    button("previous", "back", "‹ Back", {}, () => setStep(entry, "reflect")),
    heading("h2", "Ready to submit?", "title-large", "detail-heading"),
    element(
      "div",
      { className: "stack" },
      element("h3", { text: entry.title }),
      element("p", { className: "sub", text: entry.date }),
    ),
    studentRecording(entry),
    reflectionSection("Your reflection", entry),
    entryFacts(entry),
    element(
      "section",
      { className: "ruled" },
      element("h3", { text: "After you submit" }),
      element("p", {
        text: `The teachers of ${course} can see and hear this entry. You can no longer change or delete it.`,
      }),
    ),
    element(
      "div",
      { className: "actions" },
      errorText("submit-error"),
      commandButton("submit", "Submit", () => submitEntry(entry)),
      button("keep", "button line", "Keep as draft", {}, () => keepAsDraft(entry)),
      state.online
        ? null
        : element("p", { className: "foot", text: "You are offline. The entry is sent as soon as there is a connection." }),
    ),
  );
}

function renderReceipt(page, entry) {
  const queued = entry.submitQueued;
  const symbol = element("span", { className: `receipt-symbol status ${queued ? "wait" : ""}` }, icon(queued ? "clock" : "checkFilled"));
  append(
    page,
    element(
      "div",
      { className: "stack" },
      symbol,
      heading("h2", queued ? "Waiting for a connection" : "Submitted", "title-large", "detail-heading"),
      element("p", {
        text: queued
          ? "Your teachers cannot see it yet. It is sent as soon as there is a connection."
          : `The teachers of ${course} can see it now. Their feedback appears in this entry.`,
      }),
    ),
    element(
      "div",
      { className: "stack" },
      element("h3", { text: entry.title }),
      element("p", { className: "sub", text: entry.date }),
    ),
    studentRecording(entry),
    reflectionSection("Your reflection", entry),
    element(
      "div",
      { className: queued ? "actions" : "actions narrow-only" },
      button("done", "button narrow-only", "Done", {}, closeEntry),
      queued
        ? button("withdraw", "button line", "Back to draft", {}, () => {
            entry.submitQueued = false;
            setStep(entry, "check");
          })
        : null,
    ),
  );
}

function renderDetails(page, entry) {
  append(
    page,
    element("div", { className: "stack" }, entryStatus(entry), goalAndDate(entry)),
    studentRecording(entry),
    feedbackSection(entry),
    reflectionSection("Your reflection", entry),
    entryFacts(entry),
  );
}

function renderStudentEntry() {
  const page = element("div", { className: "page" }, backButton("Journal"));
  detailPane.append(page);
  if (state.creating) {
    renderNewEntry(page);
    return;
  }
  const entry = findEntry(state.selected.student);
  if (entry.status === "reviewed") {
    renderDetails(page, entry);
  } else if (entry.status === "submitted" || entry.submitQueued) {
    renderReceipt(page, entry);
  } else if (!entry.recording) {
    renderRecord(page, entry);
  } else if (entry.step === "check") {
    renderCheck(page, entry);
  } else {
    renderReflect(page, entry);
  }
}

// Teacher

function selectFirstInQueue() {
  state.selected.teacher = queueEntries()[0]?.id ?? null;
}

function renderQueue() {
  const tab = (value, label) =>
    button(
      `filter-${value}`,
      "",
      `${label} ${queueEntries(value).length}`,
      { "aria-pressed": String(state.filter === value) },
      () => {
        leaveEntry();
        state.filter = value;
        selectFirstInQueue();
        render();
        announce(`${label}: ${queueEntries().length} entries.`);
      },
    );
  listPane.append(
    element("div", { className: "pane-head" }, heading("h2", course, "", "list-heading")),
    element(
      "div",
      { className: "tabs", attributes: { role: "group", "aria-label": "Submissions" } },
      tab("review", "To review"),
      tab("reviewed", "Reviewed"),
    ),
  );
  const rows = queueEntries().map((entry) => {
    const current = entry.id === state.selected.teacher;
    const row = button(`row-${entry.id}`, "row", "", current ? { "aria-current": "true" } : {}, () => openEntry(entry.id));
    append(
      row,
      element(
        "span",
        { className: "row-line" },
        element("span", { className: "row-title", text: entry.student }),
        element("span", { className: "sub tabular", text: formatTime(entry.recording.length) }),
      ),
      element("span", { className: "sub", text: entry.title }),
    );
    return element("li", {}, row);
  });
  listPane.append(
    rows.length
      ? element("ul", { className: "rows" }, ...rows)
      : element("p", {
          className: "pane-text sub",
          text: state.filter === "review" ? "New submissions will appear here." : "Submissions you have reviewed will appear here.",
        }),
  );
}

function draftFor(entry) {
  entry.draft ??= { verdict: null, text: "", marks: [] };
  return entry.draft;
}

function addMark(entry) {
  const draft = draftFor(entry);
  const seconds = Math.floor(entry.position);
  let mark = draft.marks.find((item) => item.seconds === seconds);
  const exists = Boolean(mark);
  if (!exists) {
    mark = { id: `${entry.id}-${seconds}`, seconds, note: "" };
    draft.marks.push(mark);
  }
  render();
  announce(exists ? `There is already a mark at ${formatTime(seconds)}.` : `Mark set at ${formatTime(seconds)}.`);
}

function draftMarkList(entry, marks) {
  const draft = draftFor(entry);
  const list = element("ul", { className: "notes" });
  marks.forEach((mark, index) => {
    const play = button(`note-${mark.id}`, "", "", { "data-mark": mark.id }, () => playMark(entry, mark));
    play.setAttribute("aria-label", `Play from mark ${mark.letter} at ${formatTime(mark.seconds)}`);
    append(play, markBox(mark.letter), element("span", { className: "foot tabular", text: formatTime(mark.seconds) }));
    const remove = button(`remove-${mark.id}`, "text-button", "Remove mark", { "aria-label": `Remove mark ${mark.letter}` }, () => {
      draft.marks = draft.marks.filter((item) => item !== mark);
      const next = marks[index + 1] ?? marks[index - 1];
      render(next ? `remove-${next.id}` : "add-mark");
      announce(`Mark ${mark.letter} removed.`);
    });
    const input = element("textarea", {
      className: "field note-field",
      attributes: {
        rows: "2",
        "data-key": `text-${mark.id}`,
        "aria-label": `Note for mark ${mark.letter}`,
        placeholder: "Note",
        maxlength: "1000",
        ...invalidFor(`text-${mark.id}`),
      },
    });
    input.value = mark.note;
    input.addEventListener("input", () => {
      mark.note = input.value;
    });
    list.append(
      element(
        "li",
        { className: "draft-note", attributes: { "data-note": mark.id } },
        element("div", { className: "draft-note-head" }, play, remove),
        input,
      ),
    );
  });
  return list;
}

function sendFeedback(entry) {
  const draft = draftFor(entry);
  if (!draft.verdict) {
    showError("Choose a status before sending.", "verdict-accepted");
    return;
  }
  if (!draft.text.trim()) {
    showError("Write a comment before sending.", "comments");
    return;
  }
  const unnamed = draft.marks.find((mark) => !mark.note.trim());
  if (unnamed) {
    showError("Add a note to every mark, or remove the mark.", `text-${unnamed.id}`);
    return;
  }
  stopPlayback();
  entry.feedback = { verdict: draft.verdict, text: draft.text.trim(), date: "Today", marks: draft.marks };
  entry.draft = undefined;
  entry.status = "reviewed";
  state.sent = entry.id;
  state.error = null;
  render("detail-heading");
  announce("Feedback sent. No request was made.");
}

function composer(entry, marks) {
  const draft = draftFor(entry);
  const choices = element(
    "div",
    { className: "segmented", attributes: { role: "radiogroup", "aria-label": "Status", ...invalidFor("verdict-accepted") } },
    ...Object.entries(verdicts).map(([value, { label }]) => {
      const radio = element("input", {
        attributes: { type: "radio", name: "verdict", value, "data-key": `verdict-${value}` },
      });
      radio.checked = draft.verdict === value;
      radio.addEventListener("change", () => {
        draft.verdict = value;
      });
      return element("label", {}, radio, element("span", { text: label }));
    }),
  );
  const comments = element("textarea", {
    className: "field",
    attributes: {
      "data-key": "comments",
      "aria-label": "Comments",
      placeholder: "Comments",
      maxlength: "10000",
      ...invalidFor("comments"),
    },
  });
  comments.value = draft.text;
  comments.addEventListener("input", () => {
    draft.text = comments.value;
  });
  const submit = button("send", "button", "Send feedback", { type: "submit" });
  submit.append(simulationTag());
  const form = element(
    "form",
    { className: "composer", attributes: { novalidate: "", "aria-label": "Feedback" } },
    element("h3", { text: "Feedback" }),
    choices,
    comments,
    marks.length ? draftMarkList(entry, marks) : element("p", { className: "foot", text: "Marks you add appear here." }),
    errorText("send-error"),
    submit,
    element("p", {
      className: "foot",
      text: `Only ${entry.student.split(" ")[0]} and the teachers of this course see this.`,
    }),
  );
  form.addEventListener("submit", (event) => {
    event.preventDefault();
    sendFeedback(entry);
  });
  return form;
}

function renderSent(page) {
  const entry = findEntry(state.sent);
  const next = queueEntries("review")[0];
  append(
    page,
    statusLabel("Feedback sent", "checkFilled", "ok", "large"),
    heading("h2", entry.title, "", "detail-heading"),
    element("p", { text: `${entry.student} can see it now.` }),
    element(
      "div",
      { className: "actions" },
      button("next", "button", next ? "Next submission" : "Back to the queue", {}, () => {
        leaveEntry();
        state.filter = "review";
        selectFirstInQueue();
        state.view = next ? "entry" : "list";
        render(next ? "detail-heading" : "list-heading");
      }),
    ),
  );
}

function renderTeacherEntry() {
  if (state.sent) {
    const page = element("div", { className: "page" }, backButton("Submissions"));
    detailPane.append(page);
    renderSent(page);
    return;
  }
  const entry = findEntry(state.selected.teacher);
  if (!entry) {
    detailPane.append(
      element(
        "div",
        { className: "page" },
        backButton("Submissions"),
        heading("h2", "Nothing to review", "", "detail-heading"),
        element("p", { className: "sub", text: "New submissions will appear here." }),
      ),
    );
    return;
  }
  const open = entry.status === "submitted";
  const marks = lettered(open ? draftFor(entry).marks : entry.feedback.marks);
  const add = open ? button("add-mark", "button line small add-mark", `Set mark at ${formatTime(entry.position)}`, {}, () => addMark(entry)) : null;
  const page = element(
    "div",
    { className: "page" },
    backButton("Submissions"),
    element(
      "div",
      { className: "stack" },
      element("p", { className: "sub", text: `${entry.student}, ${entry.date}` }),
      heading("h2", entry.title, "", "detail-heading"),
    ),
    recordingPanel(entry, marks, add),
    reflectionSection("Reflection", entry),
    open ? null : feedbackSection(entry),
  );
  detailPane.append(open ? element("div", { className: "review" }, page, composer(entry, marks)) : page);
}

// Page

function isShown(node) {
  return Boolean(node) && node.getClientRects().length > 0;
}

function findKey(key) {
  return key ? app.querySelector(`[data-key="${CSS.escape(key)}"]`) : null;
}

function render(focusKey) {
  const active = document.activeElement;
  const key = focusKey ?? (app.contains(active) ? active.dataset.key : null);
  panel = null;
  listPane.replaceChildren();
  detailPane.replaceChildren();
  app.dataset.view = state.view;
  if (state.role === "teacher") {
    renderQueue();
    renderTeacherEntry();
  } else {
    renderJournal();
    renderStudentEntry();
  }
  document.querySelectorAll("[data-role]").forEach((node) => {
    node.setAttribute("aria-pressed", String(node.dataset.role === state.role));
  });
  panel?.layout();
  panel?.update();

  if (!key) {
    return;
  }
  // The control that was used may be gone or hidden; then the heading of what replaced it gets focus.
  let target = findKey(key);
  if (!isShown(target)) {
    target = [findKey("detail-heading"), findKey("list-heading")].find(isShown);
  }
  target?.focus({ preventScroll: true });
  target?.scrollIntoView({ block: "nearest" });
}

document.querySelectorAll("[data-role]").forEach((node) => {
  node.addEventListener("click", () => {
    leaveEntry();
    state.role = node.dataset.role;
    state.view = "list";
    if (state.role === "teacher" && !queueEntries().some((entry) => entry.id === state.selected.teacher)) {
      selectFirstInQueue();
    }
    render();
    announce(`${node.textContent.trim()} view.`);
  });
});

document.querySelector("#reset-demo").addEventListener("click", () => {
  stopPlayback();
  globalThis.clearInterval(recordingTimer);
  recording = null;
  state = freshState();
  render();
  announce("Demo reset to the mock data.");
});

globalThis.addEventListener("resize", () => panel?.layout());

render();
