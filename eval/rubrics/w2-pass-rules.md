# Rules given to every W2 pass subagent (word for word from the design)

- The target is the writing-for-agents levers only. Do not change the text to the STE register. Do not respell to American. Do not reword for style.
- Loop per file: take a snapshot, run the baseline gate, edit, run the gate, then keep the edit or revert it.
- Allowed edits: delete whole no-op sentences; remove duplicated meanings and keep one source of truth; sharpen descriptions (front-load the leading word, one trigger per branch); change a negation to a positive target; move reference that only some branches need into a sibling file behind a pointer.
- Protected content: safety and hard rules are never deleted, only deduplicated. This includes the bastion ban, the shared-write confirmation, the MR/PR state confirmation, draft-by-default, and the rules against speculative code and speculative claims. A negation kept as a guardrail gets a positive target next to it.
- Review: a separate reviewer agent approves each surface. The author does not approve its own edits.
