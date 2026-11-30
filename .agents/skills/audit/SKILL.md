---
name: audit
description: Audit recent work — trace error paths, probe edge cases, fix any bugs or gaps found
---

Audit the work you just did in this session. Don't stop at "it compiles" or
"it looks right" — go hunting for what's wrong.

1. **Retrace the changes.** List every file you touched and re-read its final
   state, not the diff you remember.
2. **Trace every error path.** Empty, nil or malformed input; an unexpected
   caller; a dependency that throws, times out or is offline; a permission
   that is denied or limited; a purchase that is pending, cancelled or
   refunded. Walk the failure branches, not just the happy path.
3. **Hunt edge cases that apply:** first launch vs. repeat; backgrounding
   mid-task; low memory and low storage; small and large phones and any
   special device the app targets (e.g. iPhone Duo); rotation; Dynamic Type;
   dark mode; VoiceOver; slow or no network; concurrency and cancellation;
   empty collections; unicode; time zones and locales (money and dates).
   For the web: mobile and desktop widths, no-JS/slow loads, form errors.
4. **Check the surrounding contract.** Callers, tests, types, the Worker ↔
   client contract, `project.yml` membership. Search for references to
   anything you removed or renamed.
5. **Fix what you find**, directly. For anything genuinely ambiguous, call it
   out rather than guessing.
6. **Report** a short list: what you checked, what you fixed, and anything you
   left alone and why.

If the work was already solid, say so in one line. Don't manufacture busywork.
