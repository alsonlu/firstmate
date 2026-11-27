#!/usr/bin/env node
// Semantic policy for the session guards: does a shell command hand-poll the
// primary session, or reopen a Lavish board that is already open?
//
// long-sleep (only with --primary): a `sleep` of 30 seconds or more anywhere in
// the command, including loop bodies, subshells, brace groups, and command
// substitutions. The captain's chat cannot be answered while the primary
// sleeps, and bin/fm-procevent-when.sh arm already polls without tokens.
// A sleep whose duration is an expansion is unknown and allowed.
//
// lavish-reopen: `lavish-axi <file>` or `lavish-axi <file> --reopen` when the
// bare `lavish-axi` listing shows a session for that file whose status is not
// ended or closed. Re-running it opens a second browser window for the same
// board; an edit to the file already reaches the open window. Subcommands such
// as poll, reply, and end are never refused. A relative file resolves against
// --cwd. A missing lavish-axi, a failed listing, or an unparsable one allows.
//
// The shell tokenizer and command-position analysis are imported from
// bin/fm-arm-command-policy.mjs, the sole owner of firstmate's shell
// classification. This policy never evaluates or runs any byte of the
// submitted command. bin/fm-session-pretool-check.sh is its transport.
//
// Output: `allow`, or `deny<TAB><code><TAB><reason>`.

import { Lexer, splitProgram, commandPosition } from "./fm-arm-command-policy.mjs";
import { execFileSync } from "node:child_process";
import { realpathSync } from "node:fs";
import { basename, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const SLEEP_LIMIT_SECONDS = 30;
const MAX_DEPTH = 8;
const RESERVED = new Set(["!", "do", "then", "else", "elif", "if", "while", "until", "time"]);
const LAVISH_SUBCOMMANDS = new Set(["poll", "reply", "end", "export", "share", "stop", "playbook", "design"]);
const UNIT_SECONDS = { "": 1, s: 1, m: 60, h: 3600, d: 86400 };

// Every executed command in the program, as { command, args } of word tokens,
// with leading reserved words, assignments, and wrappers already skipped.
function commands(program, depth = 0, out = []) {
  if (depth > MAX_DEPTH) return out;
  const lexed = new Lexer(program).tokenize();
  if (lexed.error) return out;
  for (const node of splitProgram(lexed.tokens).nodes) {
    let tokens = node;
    while (tokens[0]?.type === "word" && tokens[0].literal && RESERVED.has(tokens[0].value)) tokens = tokens.slice(1);
    for (const token of tokens) {
      if (token.type === "group") commands(token.content, depth + 1, out);
      for (const sub of token.subs || []) commands(sub.content, depth + 1, out);
    }
    const position = commandPosition(tokens);
    if (position.command) out.push({ command: position.command, args: position.words.slice(position.index + 1) });
  }
  return out;
}

function sleepSeconds(args) {
  let total = 0;
  for (const word of args) {
    if (!word.literal || word.subs.length > 0) return null;
    if (word.value === "infinity") return Infinity;
    const match = /^(\d+(?:\.\d*)?|\.\d+)([smhd]?)$/.exec(word.value);
    if (!match) return null;
    total += Number(match[1]) * UNIT_SECONDS[match[2]];
  }
  return total;
}

function canonical(path) {
  try {
    return realpathSync(path);
  } catch {
    return resolve(path);
  }
}

function lavishTarget(args, cwd) {
  const file = args.find((word) => !word.value.startsWith("-"));
  if (!file || !file.literal || file.subs.length > 0 || LAVISH_SUBCOMMANDS.has(file.value)) return null;
  return canonical(resolve(cwd, file.value));
}

// Map of canonical file -> url for every listed session that is still live.
function liveLavishSessions() {
  let listing;
  try {
    listing = execFileSync("lavish-axi", [], { encoding: "utf8", timeout: 5000, stdio: ["ignore", "pipe", "ignore"] });
  } catch {
    return null;
  }
  const live = new Map();
  for (const line of listing.split("\n")) {
    const match = /^\s+(.+),([A-Za-z_-]+),"?(https?:\/\/[^",]+)"?,/.exec(line);
    if (!match || /^(ended|closed)/.test(match[2])) continue;
    live.set(canonical(match[1]), match[3]);
  }
  return live;
}

function decision(command, { primary = false, cwd = process.cwd() } = {}) {
  const found = commands(command);
  if (primary) {
    for (const { command: word, args } of found) {
      if (basename(word.value) !== "sleep") continue;
      const seconds = sleepSeconds(args);
      if (seconds === null || seconds < SLEEP_LIMIT_SECONDS) continue;
      return {
        decision: "deny",
        code: "long-sleep",
        reason: `the primary session must not sleep ${SLEEP_LIMIT_SECONDS}s or more inside a turn: the captain's chat cannot be answered while it sleeps. Register the wait instead with bin/fm-procevent-when.sh arm <name> --condition <argv>... --action <argv>..., which polls without tokens and wakes this session once, then end the turn.`,
      };
    }
  }
  const targets = found
    .filter(({ command: word }) => basename(word.value) === "lavish-axi")
    .map(({ args }) => lavishTarget(args, cwd))
    .filter(Boolean);
  if (targets.length === 0) return { decision: "allow" };
  const live = liveLavishSessions();
  if (!live) return { decision: "allow" };
  for (const target of targets) {
    const url = live.get(target);
    if (!url) continue;
    return {
      decision: "deny",
      code: "lavish-reopen",
      reason: `the Lavish board ${target} is already open at ${url}; running lavish-axi on it again opens a second window. Edit the file and it reaches the open window, use lavish-axi poll or reply to talk to it, and if the captain lost the window give them that URL.`,
    };
  }
  return { decision: "allow" };
}

function parseArguments(argv) {
  const result = { command: "", primary: false, cwd: process.cwd() };
  for (let i = 0; i < argv.length; i += 1) {
    const name = argv[i];
    if (name === "--command" || name === "--cwd") {
      if (i + 1 >= argv.length) throw new Error(`${name} requires a value`);
      result[name.slice(2)] = argv[i + 1];
      i += 1;
      continue;
    }
    if (name === "--primary") {
      result.primary = true;
      continue;
    }
    throw new Error(`unknown argument: ${name}`);
  }
  return result;
}

function invokedDirectly() {
  const entry = process.argv[1];
  if (!entry) return false;
  const self = fileURLToPath(import.meta.url);
  try {
    return realpathSync(entry) === realpathSync(self);
  } catch {
    return entry === self;
  }
}

if (invokedDirectly()) {
  try {
    const args = parseArguments(process.argv.slice(2));
    const result = args.command ? decision(args.command, args) : { decision: "allow" };
    process.stdout.write(result.decision === "allow" ? "allow\n" : `deny\t${result.code}\t${result.reason}\n`);
  } catch (error) {
    process.stderr.write(`${error.message}\n`);
    process.exitCode = 1;
  }
}

export { decision };
