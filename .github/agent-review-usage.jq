# Turns Claude Code's JSON result (`claude -p --output-format json`) into a usage report for the
# job summary of an agent run: the pull request review (runbook 09) and the nightly findings
# (runbook 12). It prints only what Claude Code reported: a missing field shows as "not reported",
# never as 0 or an estimate of ours.
# Run with: jq -r --arg max_turns 40 -f .github/agent-review-usage.jq result.json

def show: if . == null then "not reported" else tostring end;
def secs: if . == null then "not reported" else "\((. / 100 | round) / 10) s" end;
def usd: if . == null then "not reported" else "$\((. * 10000 | round) / 10000)" end;

"### Usage of this run",
"",
"| What | Value |",
"| --- | --- |",
"| Result | \(.subtype | show) |",
"| Turns | \(.num_turns | show) (cap: \($max_turns)) |",
"| Wall time | \(.duration_ms | secs) |",
"| Time in model calls | \(.duration_api_ms | secs) |",
"| API-price equivalent | \(.total_cost_usd | usd) |",
"",
(if (.modelUsage // {} | length) > 0 then
  "| Model | Input tokens | Cache write | Cache read | Output tokens |",
  "| --- | --- | --- | --- | --- |",
  (.modelUsage | to_entries[]
    | "| \(.key) | \(.value.inputTokens | show) | \(.value.cacheCreationInputTokens | show) | \(.value.cacheReadInputTokens | show) | \(.value.outputTokens | show) |")
else
  "Tokens for the whole run: input \(.usage.input_tokens | show), cache write \(.usage.cache_creation_input_tokens | show), cache read \(.usage.cache_read_input_tokens | show), output \(.usage.output_tokens | show)."
end),
"",
"What these numbers are, and aren't:",
"",
"- **API-price equivalent** is Claude Code's own estimate of what this run would cost on the pay-per-use API. The Pro plan bills nothing per run.",
"- **Pro plan usage** (the 5-hour and weekly limits) isn't reported per run, and this job can't see it. Compare claude.ai > Settings > Usage before and after a run.",
"- **Tokens** are as Claude Code reported them, per model actually used (the `sonnet` alias resolves to a specific model). Cache reads are prompt text re-read from the prompt cache; on the API they cost about a tenth of normal input.",
""
