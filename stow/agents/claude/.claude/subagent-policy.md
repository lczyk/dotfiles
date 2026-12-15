# subagent model policy

fresh subagents in claude code always run **haiku at `medium` effort** (`CLAUDE_CODE_SUBAGENT_MODEL=haiku`, `CLAUDE_CODE_SUBAGENT_MODEL_FORCE=1`, `maxEffortLevel = "medium"`), whatever the main session uses.

- passing `model:` or higher effort overrides on a spawn has no effect -- skip them.
- delegate tightly scoped, explicit work (search, fan-out, mechanical edits, verification) and keep open-ended reasoning in the main session.
- from opus / fable, push heavy-context parallelisable work down to haiku subagents.
- avoid `subagent_type: fork` -- forks inherit the main model and effort instead of the haiku pin. spawn a fresh subagent instead.
