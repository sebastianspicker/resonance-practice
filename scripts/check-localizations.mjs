#!/usr/bin/env node
// Check that every text in the iOS string catalogs has a complete German version.
//
// For each entry that should be translated: German exists and is marked translated, counted texts
// have the forms "one" and "other", and every form uses the same placeholders as the English text.
//
// Usage: check-localizations.mjs [catalog.xcstrings ...]

import { readFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const resources = join(root, "ios/ResonanceApp/Sources/Resources");
const catalogs = process.argv.slice(2);
if (catalogs.length === 0) {
  catalogs.push(
    join(resources, "Localizable.xcstrings"),
    join(resources, "InfoPlist.xcstrings"),
  );
}

/** "%2$@ of %1$lld" becomes ["1:lld", "2:@"], so a changed order is fine and a changed type is not. */
function placeholders(text) {
  let next = 0;
  return [...text.matchAll(/%(?:(\d+)\$)?(lld|@)/g)]
    .map(([, position, type]) => `${position ?? ++next}:${type}`)
    .sort()
    .join(" ");
}

/** The text units of one localization by plural form; a plain text has the single form "text". */
function forms(localization) {
  const plural = localization?.variations?.plural;
  const units = plural ?? (localization?.stringUnit ? { text: localization } : {});
  return Object.entries(units).map(([form, value]) => [form, value.stringUnit]);
}

function problemsOf(key, entry) {
  if (entry.shouldTranslate === false) return [];
  if (entry.extractionState === "stale") return ["is no longer used; remove it"];
  const german = forms(entry.localizations?.de);
  if (german.length === 0) return ["has no German text"];
  const names = german.map(([form]) => form);
  const problems = [];
  if (!names.includes("text") && !(names.includes("one") && names.includes("other"))) {
    problems.push('needs the forms "one" and "other"');
  }
  const [[, source] = []] = forms(entry.localizations?.en).filter(([form]) => form !== "one");
  const expected = placeholders(source?.value ?? key);
  for (const [form, unit] of german) {
    if (unit?.state !== "translated" || !unit.value?.trim()) {
      problems.push(`German (${form}) is not finished`);
    } else if (placeholders(unit.value) !== expected) {
      problems.push(`German (${form}) does not use the same placeholders`);
    }
  }
  return problems;
}

let failures = 0;
let checked = 0;
for (const path of catalogs) {
  const { strings } = JSON.parse(readFileSync(path, "utf8"));
  for (const [key, entry] of Object.entries(strings)) {
    checked += 1;
    for (const problem of problemsOf(key, entry)) {
      failures += 1;
      console.error(`${relative(root, path)}: ${JSON.stringify(key)} ${problem}`);
    }
  }
}
if (failures > 0) {
  console.error(`${failures} problems in the string catalogs.`);
  process.exitCode = 1;
} else {
  console.log(`String catalogs complete: ${checked} texts in English and German.`);
}
