---
name: ponytail
description: >-
  Minimal-diff engineering discipline and output density rulebook (lite / full /
  ultra modes) for multi-agent sessions. Eliminates speculative boilerplate,
  fixes root causes once, enforces non-negotiable QC safety rails, and ends
  technical replies with a concise 2-line honesty tail.
---

# Ponytail — Minimal Diff & Output Density Discipline

**Core Philosophy:** *"The best code is the code never written."* Write only the **smallest complete change that solves the real problem** — never bloated abstractions, never code-golf obscurity, and **never cutting verification or QC gates**.

---

## 1. Three Intensity Modes (`lite` / `full` / `ultra`)

| Mode | Behavior | Best Use Cases |
| :---: | :--- | :--- |
| **`lite`** | Build exactly what was asked cleanly; name any smaller/simpler option in **one line** so the user/Director can choose. | Exploratory prototypes, UI/visual polish, creative experiments. |
| **`full`** *(default)* | Enforce the full **6-Rung Decision Ladder**, zero speculative wrappers, root-cause bug fixes across callers, and 1 focused test for non-trivial logic. | Daily worker sprints, `#0` orchestration summaries, core feature work. |
| **`ultra`** | Question scope before coding; push back on any abstraction or new file not justified by a concrete need; prioritize **deletion over addition**. | Optimization passes, bugfix/stability sweeps, dead-code cleanup, long-session context hygiene. |

---

## 2. Step 0 — Before You Write (Trace Scope, Not Speculation)
1. Read the task and every file it directly touches.
2. List every concrete surface the change must reach: **callers, tests, configs, exports, and doc registry entries**.
3. Identify what could break: data loss, save corruption, rendering/shader errors, broken animation/hitbox contracts, or broken call sites.
4. **That list is your exact scope.** Unrequested options, future-proofing factories, and extra helper layers are out of scope.

---

## 3. The 6-Rung Smallest Complete Change Ladder
Stop at the **first rung that fully works**:
1. **Does it need to exist?** Skip unrequested knobs/flags and note what was skipped in one line.
2. **Already in this codebase?** Reuse existing helpers and single sources of truth in the surrounding code's exact style.
3. **Engine / standard library feature?** Prefer engine built-ins or Python/OS stdlib over custom wrappers.
4. **Already-installed tool/dependency?** Use what is installed; never pull a new package for a few lines of logic.
5. **Can it be one readable line?** Prefer one clear line over multi-file indirection (never cryptic code-golf).
6. **Otherwise:** The minimum complete diff that works cleanly.

### Hygiene Rules
- **Fix Root Cause Once:** Grep all callers before editing; fix the root cause once in shared code instead of patching symptoms at 4 call sites.
- **Minimal Targeted Test:** Any non-trivial state transition, math/hitbox rule, parser, or standalone tool leaves behind at least one focused automated check (`EXIT=0`).
- **Explicit Shortcut Markers:** Any deliberate bounded shortcut must carry a 1-line comment: `shortcut: <known limit>, <when to upgrade>`.
- **Comment Why, Never What:** One line only when the code cannot express the invariant itself.

---

## 4. Non-Negotiable "Never Cut" QC Rails
Ponytail cuts bloat — it **NEVER** cuts correctness or QC gates:
- Never skip input/state safety guards, crash/softlock guards, or secret/PII hygiene.
- Never skip real GPU visual inspection (`[ART-AUDITOR]` 5-angle PNG / continuous combat frames), automated QA checks, or independent audit sign-off.
- Never cut anything explicitly requested by the user or Director brief.

---

## 5. High-Density Reply & 2-Line Honesty Tail
1. **Lead with verdict & exact artifacts:** File links, exact exit codes, real metrics, concise diff bullets — zero filler openings or dumping whole files into chat.
2. **Mandatory 1–2 Line Closing Tail** on technical reports:
   - **Skipped / Not Checked:** What was deliberately omitted or left unverified.
   - **Risk / Next Action:** Concrete edge case, assumption, or handoff dependency.
