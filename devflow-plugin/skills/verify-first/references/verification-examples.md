# Verification examples

## Browser probes

- **Test a different path before claiming absence.** `window.Relay` was undefined in Facebook Marketplace. The live module probe below found 2,488 records, including 24 car listings with price, location, and seller data. A missing global did not establish a missing feature.

  ```js
  require('CometRelayEnvironment').getStore().getSource().getRecordIDs()
  ```

- **Test the app, not its HTML shell.** A Vite development server returned HTTP 200 and the expected page title while a stale generated module prevented the app from rendering. Open the page in a real browser, check the console for module errors, and assert that the expected UI renders or responds to input. Use a deliberately broken import to check that the probe detects this failure.

## Effective GitLab CI configuration for an Atlas migration

Set `project_id` to the GitLab project ID and `head_sha` to the candidate commit SHA. Start with GitLab's static parent lint, not a generic YAML parser:

```bash
set -o pipefail
glab api --method GET "projects/$project_id/ci/lint" \
  --raw-field "content_ref=$head_sha" --raw-field 'include_jobs=true' \
  | jq -e 'select(.valid) | {merged_yaml, includes, jobs}'
```

This pins the input file, not the pipeline context or mutable include revisions. If includes or job rules depend on pipeline source, ref, or inputs, use GitLab's expansion and job evidence for the target context. For example, static lint does not prove that a merge-request-only include resolved. Leave the context-dependent claim unverified if the effective configuration is unavailable. Do not start a deployment to obtain this evidence.

If an affected child pipeline is generated at runtime, obtain the generated YAML from the candidate revision. Set `child_yaml` to that file and lint it separately. For static lint of a child with no unresolved includes:

```bash
jq -Rs '{content: ., include_jobs: true}' "$child_yaml" \
  | glab api --method POST "projects/$project_id/ci/lint" --input - \
  | jq -e 'select(.valid) | {merged_yaml, includes, jobs}'
```

A static POST does not pin include resolution to the candidate SHA. If the child has unresolved includes, use the consumer's expansion in an isolated context with the same include revisions and verify what resolved. For job-selection rules, inspect the evaluated jobs in the relevant pipeline source and ref context. Static lint cannot prove which jobs a production child selects.

In each relevant expanded parent or child job, assert that the intended command is present and that setup, rules, and dry-run or apply mode match the intended contract. Use a known-bad output that omits the command or changes the mode to show that those assertions fail. For a default, compare the baseline and candidate outputs with the same unchanged inputs. A valid lint result does not prove that an include preserves a command, that the job ran, or that the migration took effect.
