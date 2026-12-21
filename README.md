# AI Council 4.1
A standalone, local multi-AI collaboration workspace. Runs independently of Operator. GitHub hosts the optional release feed. Python 3.9+; standard library only for collaboration; OpenSSL is required for signed updates. Tested with the available Python runtime. macOS/Linux supported in design; the versioned installer uses POSIX file locking and symlinks, so Windows is not supported by this distribution.

## macOS desktop app (v4.1)
### Reliable, signed Mac updates
The Mac app uses [Sparkle 2.11](https://sparkle-project.org/documentation/) for complete-bundle updates. In the dashboard choose **Settings → Open Mac software & recovery**, or use the application menu. Builds with the project's pinned public key automatically check the signed stable feed, and by default automatically download verified updates and install them on quit. Both settings are adjustable. Sparkle manages download, validation, extraction and replacement; the Python CLI updater remains separate.

Move the app to /Applications or ~/Applications before opening it. If macOS App Translocation is detected, or the running app is outside those locations, the app explains the problem and opens Applications. No quarantine bypass or blanket Gatekeeper disabling is performed. The native settings show the exact running bundle path, app version, engine health, pending update state, and last update check. The native shell uses authenticated five-second engine heartbeats; it verifies the engine version before showing the web dashboard. Restarting the engine never silently retries a paid provider call.

Existing local history is backed up once on a new app version, and a verified fresh SQLite snapshot is created before a prepared update. The engine refuses to prepare while its own sessions are active and blocks new starts after preparation. Backups live in ~/.ai-council/backups (or the configured data home), contain private history and model defaults, and are not sent anywhere. Keep them private and manage disk use; snapshots are retained rather than silently deleted. If an update cannot be prepared, the app warns before quitting. An explicit forced quit may interrupt a call or bypass the snapshot. Sparkle validates and installs safely, but **automatic post-launch rollback is not implemented**; the Recovery panel links to previous releases and local backups for manual recovery.

### One-time secure release publishing (owner only)
On a Mac with GitHub CLI authenticated as the repository owner, run `bash macos/setup_signing.sh` from the repository checkout. The script fetches the pinned Sparkle distribution, generates/reuses the council-specific Ed25519 key in the login Keychain, exports it only to a private temporary file, stores the private seed as the Actions secret `COUNCIL_SPARKLE_PRIVATE_KEY`, and stores the public key as `COUNCIL_SPARKLE_PUBLIC_KEY`. It refuses to overwrite an unrelated configured key. Do not put the private key in chat or source control. Keep a secure recovery copy of your Keychain signing key; ad-hoc signed apps cannot transparently rotate a lost key.

After the code is merged to main, run `gh workflow run macos-release.yml --repo anant-x/ai-council --ref main`. The workflow builds and tests the *extracted, exact* app ZIP, signs and verifies the archive and feed, rejects unsigned or non-increasing releases, publishes a version-specific Mac release, re-downloads and verifies its bytes, and advances the stable appcast in the dedicated mac-updates branch last. It never changes which CLI release is latest. If the stable feed write failed after publication, rerunning the workflow can recover the existing published bytes rather than overwrite them. Versions are immutable once published. CI also tests signing with a disposable key, rejecting tampered archives and feeds.

The first signing-enabled build must be installed manually; thereafter updaters trust that pinned public key. Preview builds without the public key still run, but explicitly show that updates are unconfigured. Apple Developer ID signing and notarization still require an Apple developer account and are not supplied by Sparkle signing. The release uses ad-hoc code signing pending that setup.


The SwiftUI + WebKit shell runs the existing Python council engine as an owned, bundled local process. It starts on an ephemeral loopback port, uses the existing data directory (`~/.ai-council`), and never launches a browser or Terminal. The app closes its own engine when quitting. An in-flight remote provider request may still finish and be billed.

**Apple Silicon (M1–M4 and later), macOS 13 or later:** the [Mac app workflow](https://github.com/anant-x/ai-council/actions/workflows/macos.yml) builds and smoke-tests an architecture-specific ZIP. From a successful run, download the `AI-Council-Mac-Apple-Silicon` artifact, extract the outer artifact and the contained Mac ZIP, move **AI Council.app** to Applications, and launch it from there. The contained checksum is for the Mac ZIP. This build is ad-hoc signed, not Apple Developer ID signed or notarized. macOS may block an unnotarized app; verify the GitHub build source and checksum, or build locally. Use macOS's normal app-specific approval flow if you trust this build; do not disable Gatekeeper system-wide.

The Mac bundle contains its own Python runtime; no separate Python installation or shell is required to launch it. API keys can be entered in Teams & providers and remain in memory until quit. Codex and Claude Code still need to be installed and authenticated separately. Finder launches do not inherit your shell startup files; the app searches common executable locations, but custom version-manager paths and environment-only API keys may not be available. The Python CLI, MCP, and signed CLI updater remain separate and compatible with the same history and teams. The app deliberately separates in-place CLI updates from Sparkle complete-bundle Mac updates. Automatic Mac updates require the one-time signing setup above; notarization remains separate.

### Desktop workflow
- **New council:** select a saved team or build an ordered roster (up to eight members, including repeated providers), set a chair and mode, add context, and authorize live sharing.
- **Live session:** compare member replies side by side by phase, with honest queued, running, completed, failed and interrupted states. Stop prevents new calls after requests in flight finish. Retry explicitly creates a new, separately recorded council session with the same roster and context; it reruns the entire council, not just one failed call.
- **Decision:** the chair is asked for a structured recommendation, agreements, disagreements, next steps and uncertainties. Source links point to exact saved public replies. Invalid source IDs are removed; claims citing fewer than two distinct members are flagged. These are model attributions, not independently verified facts. A chair that returns unstructured text still has its original answer displayed with a clear limitation.
- Saved teams, history, provider setup, metrics, transcript export and the prior CLI are preserved. Offline demo remains an explicitly labeled scripted simulation.

### Build locally
On a Mac with the Xcode Command Line Tools and Python 3.11 installed:
```sh
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -r macos/requirements-build.txt
python -m unittest -v
bash macos/build.sh
```
The result is `dist/macos/AI Council.app` plus a ZIP and checksum. The build script targets the host architecture; the hosted build targets arm64. Move the app to Applications. The separately distributed CLI release still follows the signed-update policy below; building the Mac app does not publish or change the CLI release feed.

## What's new in v3
- Save and reuse teams across all projects, including model IDs, roles, chair, mode and call limits. No secrets are saved in teams. The CLI and MCP can run saved teams too.
- Sequential pipeline mode for explicit role handoffs, in addition to the existing three modes.
- Attach small text/code files to the visible context field; review before sharing. Up to 60,000 characters total.
- Save persistent model defaults directly in the dashboard. Session keys still expire when the process exits; environment-based credentials remain supported.
- CLI and MCP single-peer consultations and council runs appear in the same local SQLite history as dashboard runs. The dashboard refreshes the session list every five seconds. To cancel a run started in another process, stop it from that process.
- Provider performance reports for up to 500 recent live runs: successes, errors, mean response latency and reported tokens. These are operational statistics, not quality scores or actual monetary cost.
- Versioned releases, atomic activation, signed manifest verification, checksum validation, startup checks, manual rollback and update history. No release feed or signing key is bundled.

## Verify the v3.0.0 download

Download `AI_Council_3.0.0.zip` and `SHA256SUMS` from the [v3.0.0 release](https://github.com/anant-x/ai-council/releases/tag/v3.0.0) into the same directory. Before extracting the ZIP, run the command for your operating system from that directory:

```sh
# macOS
shasum -a 256 -c SHA256SUMS
# Linux
sha256sum -c SHA256SUMS
```

Continue only if the ZIP reports `OK`. If the check fails, do not run the installer; download the files again from the release page. This checks the ZIP against GitHub's published checksum; it does not turn this manual release into a signed automatic update.

## Upgrade from v2 or install fresh
Close any existing Council Terminal session with Control+C. Extract v3 and run `bash Launch.command` inside the extracted `ai_council` folder. It installs into the same `~/.ai-council` directory. The v2 history database and `models.json` are left intact; old program files are backed up under `legacy-v2`. Global skill/MCP paths still refer to `~/.ai-council/bridge.py`, now a stable dispatcher. Session-only API keys must be reentered; environment keys are unchanged. Custom `AI_COUNCIL_HOME` is respected, but the default skill commands assume the default directory. Verify:

```sh
python3 ~/.ai-council/bridge.py version
python3 ~/.ai-council/bridge.py serve
```

### One-time release feed setup (optional; required for automatic updates)
Download the first release from [GitHub Releases](https://github.com/anant-x/ai-council/releases). The signed updater remains opt-in. If a release has no signed manifest, install that release manually; the updater never accepts unsigned updates. Use a public repository or a publicly readable HTTPS feed; this updater does not authenticate to private release assets. Never commit the private key. If you already have a trusted maintainer's feed URL and public key, skip the publisher steps and configure the feed below.

**Publisher setup** (run inside the extracted project, after creating or choosing a repository):

```sh
mkdir -p ~/.ai-council-signing && chmod 700 ~/.ai-council-signing
# Generate once only. Do not overwrite an existing signing key.
test ! -e ~/.ai-council-signing/private.pem && (umask 077; openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:3072 -out ~/.ai-council-signing/private.pem)
openssl pkey -in ~/.ai-council-signing/private.pem -pubout -out ~/.ai-council-signing/public.pem
```

Commit the source files and workflow, excluding credentials and local data. With GitHub CLI authenticated and a repository remote configured, set the Actions secret:

```sh
gh secret set COUNCIL_SIGNING_KEY < ~/.ai-council-signing/private.pem
```

Each release: increment `VERSION` in `update.py`, commit, tag the matching numeric version (e.g. `v3.1.0`) and push the tag. The included workflow tests the release, creates a ZIP, signs the manifest with RSA/SHA-256, then publishes both. It targets stable releases. For a nightly feed, publish separately with `publish.py --channel nightly` and a dedicated URL, using monotonically increasing numeric versions. Keep a secure backup of your private key. Pin the matching public key on installations through an authenticated channel. Changing the key requires explicit reconfiguration.

**Client configuration** (use the publisher public key, not the private key):

```sh
python3 ~/.ai-council/bridge.py update --feed https://github.com/anant-x/ai-council/releases/latest/download/manifest.json --public-key ~/.ai-council-signing/public.pem
```

This enables automatic checking and installation before the next dashboard startup. To manually update, run `python3 ~/.ai-council/bridge.py update`. To check only, append `--check`; for status/history, `--status`. The dashboard also provides update buttons. Stop other active CLI/MCP work before switching versions. Installed releases change atomically via a symlink; already-running processes keep their old code until restarted. The updater checks HTTPS, the pinned manifest signature, artifact size/hash, version/channel, archive paths and a smoke test in isolated state before activation. A rejected update leaves the old version active. `python3 ~/.ai-council/bridge.py update --rollback` switches to the prior v3 release and disables automatic updates until reconfigured, so the rejected version is not immediately reinstalled. The current v3 schema adds only a table; future incompatible DB migrations require their own backup and migration/rollback support. This is not yet a background updater while the app is closed, automatic post-launch rollback, or a full production-grade software distribution framework. The release workflow refuses unsigned updates after the initial v3.0.0 release.

### Reuse a team across projects
Save a roster in the dashboard's Saved teams panel. Then from any terminal:

```sh
python3 ~/.ai-council/bridge.py teams
python3 ~/.ai-council/bridge.py team Engineering -- 'Review the design and find the best approach'
python3 ~/.ai-council/bridge.py metrics
```

A saved team can also be invoked with the `run_council` MCP tool. API keys must be available to that process (environment variables), not just the dashboard session. Team calls share only the provided question, not automatically the current project tree. Explicit CLI `--project` still grants CLI peers a read-only project context; the application does not edit repositories itself.

## Start
1. Unzip the distribution and open `Launch.command` on a Mac (if blocked, open Terminal in the extracted folder and run `bash Launch.command`). Or run `python3 bridge.py install` followed by `python3 ~/.ai-council/bridge.py serve`.
2. The local browser dashboard opens at `http://127.0.0.1:8765/`. Keep the Terminal process running. Use `--port 8766` if the port is busy.
3. Click **Offline demo**, then **Start council** to see a clearly labeled simulation without keys or network calls.
4. For live work, select providers, enter session keys (or launch with their environment variables), click **Load models** if the provider supports it, pick model IDs, choose the chair, enter your task and any intentionally shared context, authorize sharing, and start the council. API key setup requires accounts with the relevant providers and may incur charges. OpenRouter provides a gateway to many models, but access varies by account. Ollama requires a running local server and an installed model.

## Provider roster
OpenAI (OPENAI_API_KEY), Claude API (ANTHROPIC_API_KEY; optionally ANTHROPIC_WORKSPACE_ID), Gemini (GEMINI_API_KEY or GOOGLE_API_KEY), DeepSeek (DEEPSEEK_API_KEY), OpenRouter (OPENROUTER_API_KEY), Grok/xAI (XAI_API_KEY), Mistral (MISTRAL_API_KEY), Groq (GROQ_API_KEY), Perplexity (PERPLEXITY_API_KEY), Together (TOGETHER_API_KEY), Fireworks (FIREWORKS_API_KEY), local Ollama, custom OpenAI-compatible API (AI_COUNCIL_CUSTOM_URL and AI_COUNCIL_CUSTOM_KEY), local Codex CLI and local Claude Code CLI. Some API models require different parameters or unsupported endpoints; choose compatible chat models. Exact model names are deliberately not hardcoded. Model listing is optional and may not work for all providers. API billing is separate from chat subscriptions. CLI usage depends on your installed CLI, login, plan and current official flags. The bridge does not access consumer web chats or your existing cloud sessions.

## Collaboration modes
- Independent: all selected agents answer concurrently, then the chair synthesizes.
- Debate: 1–3 rounds; each later round receives the prior round's public answers; the chair synthesizes the last round. This is bounded consultation, not unbounded autonomous conversation.
- Review: chair proposes a plan, remaining agents critique it, chair synthesizes.
- Pipeline: agents run in roster order, each receiving previous public replies, then the chair synthesizes. Assign roles such as architect, critic, verifier and editor.

Select up to eight agents; max 25 planned calls in a run. There are no automatic provider retries. Up to two simultaneous runs per server; worker pool limits concurrency to eight. API output limits are requested per call, not a dollar budget; CLI usage and internal token consumption are not governed by them. Stop prevents additional calls after already-running requests finish (those may still be billed). Live timeline shows call start, public answer, error, model, latency, available reported token usage and final synthesis. It does not reveal private model reasoning or stream partial answer tokens. A partially failed run is labeled partial; no synthetic answer substitutes for a live failure. You can export a text transcript, delete a saved run, or explicitly reuse its replies as context for a new task.

## Global CLI skills
Installation creates `~/.claude/skills/ai-council/SKILL.md` and `~/.agents/skills/ai-council/SKILL.md` if not conflicting. Restart both tools. In any local Claude Code or Codex project, ask “Connect to Gemini and review this plan,” “Ask Claude for a second opinion,” or use the `ai-council` skill directly. The calling agent chooses when to invoke it. No need to change your project repo. Configure persistent model IDs once:

```sh
python3 ~/.ai-council/bridge.py models gemini
python3 ~/.ai-council/bridge.py model gemini YOUR_MODEL_ID
python3 ~/.ai-council/bridge.py ask gemini -- 'Critique this design: ...'
python3 ~/.ai-council/bridge.py council --agents codex,claude,gemini --rounds 2 -- 'Compare these architecture ideas: ...'
```

Use environment variables available to the calling process; session keys in the browser server aren't shared with independent CLI processes. CLI agents use an empty local folder unless the user explicitly authorizes a project directory, e.g. `--project "$PWD"`. The API agents receive only the provided text and peer output; a folder path does not upload the project. Peer CLI commands use read-only/plan permissions and selected tools, but these are not a general OS sandbox; do not rely on them as the sole isolation boundary for untrusted project data. The primary agent, not this bridge, performs any authorized edits. Neither the dashboard nor the MCP tool launches unrestricted code execution or automatically edits repos.

## Optional MCP registration
A minimal stdio MCP server exposes `list_peers` and `ask_peer`. Register it with the current version of a compatible local MCP client. Example commands (verify with your installed client help):

```sh
claude mcp add --scope user ai-council -- python3 "$HOME/.ai-council/bridge.py" mcp
codex mcp add ai-council -- python3 "$HOME/.ai-council/bridge.py" mcp
```

The MCP server provides saved-team listing and execution in addition to individual peer consultation, but does not expose the dashboard or arbitrary existing chat history and uses the caller's environment keys and configured model IDs. These commands do not connect to ChatGPT web. There is no hosted remote MCP endpoint or direct connection to your current Claude.ai or ChatGPT conversations. A cloud deployment would require separate authentication, authorization and integration support; don't expose the local server directly to the internet.

## Local data & privacy
`~/.ai-council/history.db` stores task text, context, replies and status locally; `models.json` stores model IDs, not keys. Keys entered in the dashboard remain in process memory until exit. Environment credentials can be configured separately. Basic redaction recognizes configured keys and a few token patterns, not all personal information or secrets. Every selected provider receives the shared task and context, and later peer messages can include sensitive excerpts from the chosen project; review what you share. Provider retention and terms vary. History is not encrypted beyond local filesystem permissions. Remove runs via the dashboard or delete the local history when stopped; SQLite deletion is not guaranteed secure erasure. The server binds only to loopback, validates Host/Origin and uses a random per-process request token. Other local processes under your account are not considered adversarially isolated.

## Scope and validation
This is a runnable personal prototype, not an unlimited autonomous developer or a production multi-tenant service. Real provider calls require your credentials; offline and mocked tests verify the application mechanics. The dashboard can import small text and code files into the visible context field; it cannot attach binary files or entire folders. It has no automatic repo sync, image/audio tools, remote/cloud chat control, hard monetary cap, or ability to join this exact ChatGPT conversation. Adding those is future work. Actual results depend on provider availability and model capability.

Run tests: `python3 -m unittest -v` from the extracted folder.

