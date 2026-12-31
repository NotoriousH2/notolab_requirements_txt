# Repository Guidelines

## Project Structure & Module Organization

This repository maintains Python dependency manifests and NotoLab setup scripts. There is no application source tree, test suite, or bundled asset directory.

- `requirements_adv.txt`: advanced environment dependency set, using the PyTorch CUDA 13.0 index.
- `requirements_PEFT.txt`: PEFT-focused environment with Ollama setup support, using the PyTorch CUDA 13.0 index.
- `requirements_sLLM.txt`: small-LLM environment, using the PyTorch CUDA 13.0 index and including pinned `trl` and `transformers`.
- `requirements_aieng.txt`: AI Engineer Track expert session environment, using the PyTorch CUDA 13.0 index. Its pins stay as released for that session; do not bump it together with the fine-tuning courses.
- `requirements_agent.txt`: agent course environment (MCP, Slack, tracing/observability, browser tooling).
- llama.cpp binaries are not stored in this repository. `setup_peft.sh`, `setup_sllm.sh`, `setup_aieng.sh`, and `setup_agent.sh` download `llama-cpp-v1.2.0-sm86-linux-x64.tar.gz` (prebuilt for Compute Capability 8.6, which also runs on 8.9; built with `GGML_NATIVE=OFF` + `GGML_CPU_ALL_VARIANTS`, so the CPU backend matching the host is picked at runtime and CPUs without AVX-512 work) from the `llama-cpp-v1.2.0-sm86` GitHub release at install time. Publish a new build with `gh release create <tag> <file>` rather than committing the archive.
- `release.sh`: instructor-side release tool. `NOTOLAB_NOTES="<one change per line>" bash release.sh <version>` (patch notes are required for non-`--pre` releases) tags the current `origin/main`, bakes that tag into `NOTOLAB_REF` in copies of the five setup scripts, and publishes them plus the five manifests and the five lock files as GitHub release assets. It does **not** generate locks: it consumes validated ones from `locks/` (gitignored) and refuses to publish if a manifest's `==` pins are missing from the matching lock, or if an asset failed to upload. Locks are produced and installation-tested in a GPU container first — see Producing Locks below.
- `setup_adv.sh`, `setup_peft.sh`, `setup_sllm.sh`, `setup_aieng.sh`, `setup_agent.sh`: Linux/NotoLab bootstrap scripts that create `/workspace/lab`, install `uv`, build `/tmp/.venv`, install dependencies, register the `NotoLab` Jupyter kernel, and write runtime guidance. Each script downloads its matching `requirements_*.txt` from the ref in its `NOTOLAB_REF` variable (default `main`) at install time, so manifest edits take effect only after they are pushed to `main`. `setup_adv.sh` installs neither Ollama nor llama.cpp (8 steps); `setup_peft.sh` / `setup_sllm.sh` / `setup_aieng.sh` install both (10 steps); `setup_agent.sh` installs Ollama and llama.cpp (10 steps).

## Build, Test, and Development Commands

Use a Linux shell for setup scripts; they call `apt-get`, `curl`, `wget`, and `nvidia-smi`.

```bash
bash setup_adv.sh        # provision the advanced environment (no Ollama)
bash setup_peft.sh       # provision PEFT dependencies, llama.cpp, and Ollama
bash setup_sllm.sh       # provision small-LLM dependencies, llama.cpp, and Ollama
bash setup_aieng.sh      # provision AI Engineer Track dependencies, llama.cpp, and Ollama
bash setup_agent.sh      # provision agent-course dependencies, chromium, llama.cpp, and Ollama
uv pip compile requirements_sLLM.txt --index-strategy unsafe-best-match --emit-index-url -o requirements-lock-sLLM.txt
```

For local dependency checks, create a temporary virtual environment and install the target manifest:

```bash
uv venv .venv
uv pip install -r requirements_sLLM.txt --index-strategy unsafe-best-match
```

`--index-strategy unsafe-best-match` is required on both compile and install: inside a requirements file `--extra-index-url https://pypi.org/simple` outranks the `--index-url` PyTorch index, so without it torch is pulled from PyPI's default wheel instead of the pinned `cu130` build, and `torch==2.14.0+cu130` in a lock file fails to resolve outright.

The same index priority means a package published at the same version on both PyPI and the PyTorch index resolves to the PyPI wheel. When the PyTorch-index build is required, pin it by direct URL with its hash instead of `name==version`, as `xformers` is: `xformers @ https://download.pytorch.org/whl/cu130/xformers-0.0.35-py39-none-manylinux_2_28_x86_64.whl#sha256=...`. The PyPI 0.0.35 wheel is a cu128 build; only the cu130 wheel loads its C extension under torch 2.14.0+cu130. `release.sh` checks `name @ URL` pins against the lock just like `==` pins.

## Producing Locks

Locks are made on a GPU NotoLab pod (A40 is the reference), never on a laptop, because the resolve and the install test must see the same CUDA driver students get:

```bash
uv venv /tmp/locktest && source /tmp/locktest/bin/activate
uv pip compile requirements_sLLM.txt --index-strategy unsafe-best-match --emit-index-url -o requirements-lock-sLLM.txt
uv pip install -r requirements-lock-sLLM.txt --index-strategy unsafe-best-match
python -c "import torch; assert torch.cuda.is_available(); print(torch.__version__)"
```

Smoke-test at least a CUDA matmul, bitsandbytes 4-bit load, and a short TRL SFT+LoRA run, then copy the lock into `locks/`. Use a throwaway venv so the pod's `/tmp/.venv` is not touched.

## Install State Contract

`/workspace/lab/.notolab-env` is a contract, not a log. It is written only when a setup script runs to completion, and only as its last action; otherwise the EXIT trap writes `STATUS=failed` with `FAILED_STEP` (`0` is valid — the run died before step 1). The `STATUS` and `COURSE` key names and their values (`ok` / `failed`) are parsed outside this repository, so adding optional keys is safe, but renaming them or writing the file any earlier is not. Optional keys are per-course (`LLAMACPP`, `OLLAMA`); a missing key means the course has no such step, not a failure.

The re-run skip guard must also verify the venv still exists. The state file sits on the persistent `/workspace` volume while the venv sits on container-local `/tmp`, so a pod restart leaves `STATUS=ok` behind with no venv — skipping on the state file alone strands the student with neither a venv nor the `~/.bashrc` block.

The skip path is not a pure no-op for llama.cpp: when `/opt/llama.cpp/bin/llama-server` exists (a prebuilt install) and `llama-server --version` differs from the script's `LLAMACPP_VERSION`, it reruns `install_llamacpp` (the same function as step 8) so a release that only bumps llama.cpp reaches already-installed pods without touching the venv. It does not rewrite `.notolab-env`. The skip path also reruns `configure_jupyter_ui` (all five scripts, also called in step 7), which appends `c.ContentsManager.allow_hidden = True` to `~/.jupyter/jupyter_lab_config.py` if missing and creates the file-browser user setting `showHiddenFiles: true` only if that settings file does not exist yet. `allow_hidden` takes effect only after a Jupyter server restart; it is set before Jupyter starts by both the `lom3sqxgoc` RunPod template's start command (`bash -c "<append allow_hidden> ; exec /start.sh"`) and runpod-manager's `create_pods.py`. Bump llama.cpp by changing `LLAMACPP_VERSION` near the top of `setup_peft.sh`, `setup_sllm.sh`, and `setup_agent.sh`. `setup_aieng.sh` keeps its own `LLAMACPP_VERSION` and is left out of these bumps.

## Coding Style & Naming Conventions

Keep requirement files grouped by purpose with short comment headers and one package per line. Pin versions when compatibility matters, for example `transformers==5.20.2` or `setuptools<82.0`. Preserve variant naming: base files use `requirements*.txt`; setup scripts use `setup_*.sh` and should point to the matching requirement file. In `/workspace/lab`, setup scripts save the manifest as plain `requirements.txt` (the same name the lab repos ship, so only one manifest is ever left there, and the script overwrites it) and delete any legacy `requirements_<variant>.txt`. The lock keeps the variant token (`requirements-lock-sLLM.txt`) so a generated lock can be copied straight into `locks/` without renaming, and so `.gitignore` covers it.

Shell scripts should remain Bash-compatible, start with `#!/usr/bin/env bash` and `set -e`, and keep environment variables near the virtual environment setup.

## Testing Guidelines

There is no automated test framework. Validate changes with syntax and dependency-resolution checks:

```bash
bash -n setup_adv.sh setup_peft.sh setup_sllm.sh setup_aieng.sh setup_agent.sh
uv pip compile requirements_sLLM.txt --index-strategy unsafe-best-match --emit-index-url -o requirements-lock-sLLM.txt
python -c "import torch, transformers; print(torch.__version__)"
```

When changing CUDA, PyTorch, `transformers`, `trl`, or `bitsandbytes` versions, test in a GPU-backed NotoLab container.

## Release Notes

Every student release (`release.sh` without `--pre`) carries a short patch note in `NOTOLAB_NOTES`, one change per line; the script refuses to publish without it. Write it for students, in Korean:

- Never use the manifest names (adv, PEFT, sLLM, aieng). The adv, PEFT and sLLM courses are one group, written as "파인튜닝 과정"; the aieng course is "AI Engineer Track 전문가 세션"; the agent course is "에이전트 과정". The same applies to `NOTOLAB_COURSES`.
- List only what actually changed since the previous release: version bumps, added or removed packages, changed environment variables. Do not add lines about things that stayed the same ("에이전트 과정은 이전과 같다") or install guidance that is not a change ("Unsloth는 노트북에서 --no-deps로 설치").
- Name releases by month plus a patch counter: `2026-11`, `2026-11.1`, `2026-11.2`.

```bash
NOTOLAB_COURSES="2026년 11월 15일 이후 진행하는 파인튜닝 과정 / 에이전트 과정" \
NOTOLAB_NOTES="파인튜닝 과정: torch 2.14.0 / torchvision 0.29.0 (CUDA 13.0)
hf_transfer 제거, 모델 다운로드 가속은 HF_XET_HIGH_PERFORMANCE=1로 대체" \
bash release.sh 2026-11.2
```

## Commit & Pull Request Guidelines

Recent history mostly uses concise Conventional Commit-style messages such as `chore: pin transformers to 5.5.0`. Prefer `chore: ...` for dependency and setup updates.

Pull requests should describe which requirement variants changed, why versions were pinned or relaxed, and which validation commands were run. Link related issues when available and include setup log excerpts for environment changes.

## Security & Configuration Tips

Do not commit generated virtual environments, lock files created for one-off testing, API keys, Hugging Face tokens, or local `.claude/` settings. Keep cache paths in setup scripts on local temporary storage such as `/tmp` to avoid slow workspace I/O.
