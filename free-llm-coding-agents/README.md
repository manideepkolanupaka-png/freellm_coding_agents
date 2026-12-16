# free-llm-coding-agents

Setup scripts that point Claude Code, Codex CLI or Cline at a free LLM gateway
(FreeLLMAPI) on Windows, and then check that the thing actually works.

The gateway itself is not included. You run it, this repo wires your coding
agent to it and removes the walls that show up on a normal Windows laptop.

## Who this is for

Students and self-taught developers on Windows who want to code with Claude
Code or Codex CLI without a paid subscription, using a local gateway that
routes to free provider models.

If you already got it working, you do not need this. If you spent an hour on
`Invalid API key`, `Model metadata for auto not found` or a full C: drive, this
is that hour back.

## What it does not do

- It does not give you free models. You still need provider keys in the gateway
  dashboard, and whatever that gateway can reach is what you get.
- It does not make Claude Code run Anthropic's models, or Codex run OpenAI's
  models, unless the gateway has a key for those providers. A free pool mostly
  routes to other vendors. See "The model name is a label" below.
- It does not edit the gateway itself.

## Requirements

- Windows 10 or 11, Windows PowerShell 5.1 (the one that ships with Windows).
- Node.js 18 or newer. `node --version` should answer.
- A FreeLLMAPI gateway running: desktop app on `http://127.0.0.1:31415`, or a
  self-hosted server, usually `http://localhost:3001`.
- At least one provider key added in the gateway dashboard, and a working
  request in its Playground.

## Quick start

Two commands, Codex as the example:

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Agent codex -Url http://127.0.0.1:31415 -ApiKey "PASTE-YOUR-UNIFIED-KEY" -CacheDir D:\npm-cache
powershell -ExecutionPolicy Bypass -File .\verify.ps1
```

Then run `codex`. For Claude Code use `-Agent claude`, for Cline `-Agent cline`.
The unified key is on the gateway dashboard. If it is already saved from an
earlier setup, you can leave `-ApiKey` off and the script finds it.

The `powershell -ExecutionPolicy Bypass -File` wrapper is there because a fresh
Windows profile blocks local scripts by default. If scripts already run on your
machine, `.\setup.ps1 -Agent codex` is enough.

## What setup.ps1 does

1. Normalises the URL. If you pass one ending in `/v1` it strips it, because the
   generator adds `/v1` itself and `http://host/v1/v1` fails.
2. Checks `node` and `npx`. If either is missing it says how to install Node and
   stops. If Node is older than 18 it warns and continues.
3. Sets `npm_config_cache` to `-CacheDir` for the session, creates the folder if
   needed, and prints the free space on that drive. With no `-CacheDir` it just
   reports free space on C: and warns below 3 GB.
4. Checks whether the client itself is installed and prints the version, or the
   install command when it is not.
5. Finds the unified key in `-ApiKey`, `$env:FREELLMAPI_API_KEY`, `~\.codex\.env`,
   `~\.claude\settings.json` or the Cline provider file. The generator cannot
   write a config without a key, so it stops here with a clear message when none
   is found.
6. Runs `npx freellmapi setup-<agent> --url <root>`, with `--dry-run` when you
   pass `-DryRun`. The key goes to the generator in `FREELLMAPI_API_KEY`, not on
   the command line, so it stays out of your PowerShell history. The generator
   merges into the existing config and makes its own timestamped backup.
7. For Codex only: opens `%USERPROFILE%\.codex\config.toml` (or `$CODEX_HOME`)
   and adds `model_catalog_url` inside the `[model_providers.freellmapi]` block
   when it is missing. It backs the file up first and writes it without a BOM.
8. Calls `/v1/models` with the bearer header and prints the model ids the
   gateway really serves.
9. Tells you the command to run next for the agent you chose.

### Where the generator writes

| Agent | Files |
| --- | --- |
| `claude` | `~\.claude\settings.json`, an `env` block with `ANTHROPIC_BASE_URL`, `ANTHROPIC_AUTH_TOKEN` and `CLAUDE_CODE_AUTO_MODE_SERVER=0` |
| `codex` | `~\.codex\config.toml` and `~\.codex\.env` (the key, mode 0600) |
| `cline` | `~\.cline\data\settings\providers.json`, an `openai-compatible` provider |

These paths come from running each generator once, not from guessing.

Every step prints what it is doing. When something fails it prints the reason in
plain words and exits non-zero rather than continuing on a broken config.

### Options

| Switch | What it does |
| --- | --- |
| `-Agent claude\|codex\|cline` | Which client to configure. Required. |
| `-Url` | Gateway root, no `/v1`. Default `http://127.0.0.1:31415`. |
| `-CacheDir` | Put the npm cache here for this session. Use it when C: is full. |
| `-ApiKey` | Pass the unified key instead of letting the script find it. |
| `-DryRun` | Ask the generator for a diff and stop. Nothing is written. |
| `-SkipGenerator` | Do only the Codex catalog line and the gateway check. |

The generator owns the `# freellmapi:start` / `# freellmapi:end` block, so a
later `setup-codex` run can rewrite it and drop the catalog line. If Codex starts
warning about model metadata again, run `setup.ps1 -Agent codex -SkipGenerator`
to put it back.

## verify.ps1

Standalone. Reads the key the same way, calls `/v1/models`, and prints:

- how many ids the gateway serves
- which common coding ids you have, grouped by job (real coding work, fast and
  small, vision)
- whether `/v1/codex/models` answers, which decides if the Codex catalog line
  will work

`.\verify.ps1 -All` prints every id.

## Troubleshooting

| What you see | What it means and what to do |
| --- | --- |
| `npm ERR! code ENOSPC` or `no space left on device` while running `npx` | The npm cache filled C:. Run with `-CacheDir D:\npm-cache`, then `npm cache clean --force` to drop the old cache. If you also installed a client globally, move the global prefix off C: with `npm config set prefix "D:\npm-global"` and add `D:\npm-global` to PATH. |
| `Model metadata for auto not found` on every Codex start | Codex does not know the gateway's model ids. Add `model_catalog_url = "http://127.0.0.1:31415/v1/codex/models"` inside the `[model_providers.freellmapi]` block in `~\.codex\config.toml`. `setup.ps1` does this for you. The warning is harmless, the line fixes context window and image support. |
| `{"error":{"message":"Invalid API key","type":"authentication_error"}}` from `/v1/models` | You called the endpoint without the bearer header. The gateway needs it. In PowerShell: `$k = (Get-Content $env:USERPROFILE\.codex\.env \| Where-Object {$_ -like 'FREELLMAPI_API_KEY=*'}) -replace 'FREELLMAPI_API_KEY=',''` then `(Invoke-RestMethod -Uri http://127.0.0.1:31415/v1/models -Headers @{Authorization="Bearer $k"}).data.id`. Use the unified key from the dashboard, not a provider key. |
| `401 Invalid API key` inside the client, not from your own call | The key written into the config is stale or wrong. Copy the unified key again, then re-run `setup.ps1` with `-ApiKey <key>`. |
| `The model 'gpt-6.2-sol' does not exist` or `model_not_found` | That id is not served by your gateway. It got into the config by hand, and the gateway's own list does not include it. Run `verify.ps1 -All` and use an id from that list, or leave the model on `auto`. |
| `ECONNREFUSED 127.0.0.1:31415` | Nothing is listening. Start the gateway, or you have the wrong port: desktop app 31415, self-hosted server usually 3001. |
| `404` when calling `/v1/models` | The path is wrong. `-Url` must be the gateway root with no `/v1` on the end. `setup.ps1` strips a trailing `/v1` for you. |
| `422 no_vision_model` when sending an image | No vision model is enabled in the gateway. Enable one on the Models page (Vision filter) and add a key for its provider. |
| `running scripts is disabled on this system` | Execution policy. Run `powershell -ExecutionPolicy Bypass -File .\setup.ps1 ...` for this one script, or `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once. |
| `npx` sits at `Ok to proceed? (y)` | It is waiting for you. Answer `y`, or add `--yes` before the package name. `setup.ps1` already does. |
| `No API key supplied. Pass --api-key or set FREELLMAPI_API_KEY.` | The generator has no key to write. Re-run with `-ApiKey <unified-key>`, or set `$env:FREELLMAPI_API_KEY` first. The key is on the gateway dashboard, and it is not in any config file until the generator runs. |
| Codex starts, then answers as a model you did not pick | Nothing is broken. See the next section. |

## The model name is a label

A client shows the model id it was configured with. A free gateway then picks
whatever provider answers, and that can be a different model entirely.

On a machine here, Codex was set to a GPT id, and the first question came back
as "I'm called Nemotron and was trained by NVIDIA". Same config, different
answer. Nothing was broken, the gateway routed to a free NVIDIA model.

So the id in the client window is not proof of what served your request. To know
that, read the gateway logs: the dashboard's request log, or the server console.
It records the model that actually answered, plus fallbacks and token counts.

Practical effect: judge the output, not the label. If the answer is weak, change
the id to a stronger model from `verify.ps1` and compare.

## Which models to use for coding

Free pools change weekly, so treat this as a starting point, not a list.

- Real work (refactors, multi-file changes, debugging): `claude-opus-4-5`,
  `claude-sonnet-4-5`, `glm-5`, `qwen3-coder-plus`, `kimi-k3-nvidia-direct`,
  `devstral-2`. Slower, and worth it on anything you would otherwise review
  twice.
- Fast and small (renames, small edits, quick questions): `claude-haiku-4-5`,
  `glm-5-turbo`, `qwen3-coder`, `gpt-oss-120b`, `gemini-3.8-flash`.
- Vision (screenshots, UI, error dialogs): `claude-sonnet-4-5`,
  `gemini-3.8-flash`, `qwen-3-vl-235b-a22b-instruct`.

Two rules that matter more than the model:

1. Start on `auto` for a day. The gateway's routing tells you which ids actually
   answer on your keys.
2. Keep the context small. Free models often have a smaller window than the
   client assumes, and a long session degrades before it errors.

## Manual setup, if the scripts fail

Codex, in PowerShell:

```powershell
$env:npm_config_cache = "D:\npm-cache"
$env:FREELLMAPI_API_KEY = "PASTE-YOUR-UNIFIED-KEY"
npx @openai/codex --version
npx freellmapi setup-codex --url http://127.0.0.1:31415 --dry-run
npx freellmapi setup-codex --url http://127.0.0.1:31415
```

Then add the catalog line to `~\.codex\config.toml`:

```toml
[model_providers.freellmapi]
name = "FreeLLMAPI"
base_url = "http://127.0.0.1:31415/v1"
wire_api = "responses"
env_key = "FREELLMAPI_API_KEY"
model_catalog_url = "http://127.0.0.1:31415/v1/codex/models"
```

Claude Code, without any config file:

```powershell
$env:ANTHROPIC_BASE_URL = "http://127.0.0.1:31415"
$env:ANTHROPIC_AUTH_TOKEN = "PASTE-YOUR-UNIFIED-KEY"
$env:CLAUDE_CODE_AUTO_MODE_SERVER = "0"
claude
```

## License

MIT. See LICENSE.
