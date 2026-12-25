#!/usr/bin/env bash
set -e
set -o pipefail

# 이 스크립트가 참조할 저장소 버전(태그/브랜치).
# 릴리스로 배포된 사본에는 수업 시점 태그가 박혀 있고, main 사본은 최신을 따라간다.
# 다른 버전으로 설치하려면: NOTOLAB_REF=<태그> bash setup_agent.sh
NOTOLAB_REF="${NOTOLAB_REF:-main}"

COURSE=agent
STATE=/workspace/lab/.notolab-env

# 단계 번호는 여기 한 곳에서만 관리한다. 단계가 늘어도 로그 형식은 그대로다.
TOTAL_STEPS=10
CURRENT_STEP=0
step() { CURRENT_STEP="$1"; shift; echo "[$CURRENT_STEP/$TOTAL_STEPS] $*"; }

# --- JupyterLab 파일 브라우저 ------------------------------------------------
# 숨김 파일(.env, .notolab-env 등)이 처음부터 보이게 한다. 두 설정이 모두 있어야 한다.
#   - 서버: ContentsManager.allow_hidden. 없으면 View 메뉴의 "Show Hidden Files"
#     자체가 숨겨진다. 서버 재시작 후 반영 (create_pods.py로 만든 Pod는 이미 켜져 있음).
#   - 프론트엔드: showHiddenFiles 기본값을 true로. 브라우저 새로고침으로 반영.
# 수강생이 바꾼 설정을 덮어쓰지 않도록 이미 있는 줄/파일은 건드리지 않는다.
configure_jupyter_ui() {
    local cfg="$HOME/.jupyter/jupyter_lab_config.py"
    local fb="$HOME/.jupyter/lab/user-settings/@jupyterlab/filebrowser-extension"
    mkdir -p "$HOME/.jupyter" "$fb" || return 0
    grep -qxF "c.ContentsManager.allow_hidden = True" "$cfg" 2>/dev/null \
        || echo "c.ContentsManager.allow_hidden = True" >> "$cfg" || true
    [ -f "$fb/browser.jupyterlab-settings" ] \
        || echo '{ "showHiddenFiles": true }' > "$fb/browser.jupyterlab-settings" || true
}

# --- llama.cpp -------------------------------------------------------------
# 사전 빌드본 버전은 여기 한 곳에서만 바꾼다. [8]단계와 아래 재실행 가드의
# llama.cpp 갱신 경로가 같은 함수를 쓴다.
LLAMACPP_VERSION=1.2.0
LLAMACPP_URL="https://github.com/NotoriousH2/notolab_requirements_txt/releases/download/llama-cpp-v${LLAMACPP_VERSION}-sm86/llama-cpp-v${LLAMACPP_VERSION}-sm86-linux-x64.tar.gz"
LLAMACPP_MIN_CC=86   # 배포 바이너리는 sm_86 + CPU 변종 전체(GGML_CPU_ALL_VARIANTS)로 빌드됨
LLAMACPP_MANUAL=0

install_llamacpp() {
    # 장착된 GPU 중 가장 낮은 Compute Capability를 정수로 환산 (8.6 -> 86, 12.0 -> 120)
    # pipefail이 켜져 있으므로 nvidia-smi 실패가 여기서 스크립트를 죽이지 않게 || true 를 둔다.
    MIN_CC=$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null \
        | awk -F'[.]' 'NF==2 {v=$1*10+$2; if (m=="" || v<m) m=v} END {if (m!="") print m}' || true)

    if [ -z "$MIN_CC" ]; then
        LLAMACPP_MANUAL=1
        echo "  Compute Capability를 확인할 수 없어 건너뜁니다."
    elif [ "$MIN_CC" -lt "$LLAMACPP_MIN_CC" ]; then
        LLAMACPP_MANUAL=1
        echo "  이 GPU의 Compute Capability($MIN_CC)가 배포 바이너리 기준($LLAMACPP_MIN_CC 이상)보다 낮아 건너뜁니다."
    # 내려받기·압축 해제·바이너리 확인까지 한 조건으로 묶는다. 중간에 실패해도 아래 else의
    # 수동 설치 안내로 떨어질 뿐, 전체 설치가 중단되지 않는다 (llama.cpp는 보조 도구).
    elif curl -fsSL --retry 3 --retry-delay 2 "$LLAMACPP_URL" -o /tmp/llama-cpp.tar.gz 2>/dev/null \
         && mkdir -p /opt/llama.cpp \
         && tar xzf /tmp/llama-cpp.tar.gz -C /opt/llama.cpp 2>/dev/null \
         && [ -x /opt/llama.cpp/bin/llama-server ]; then
        rm -f /tmp/llama-cpp.tar.gz
        for b in llama-server llama-cli llama-bench llama-quantize; do
            ln -sf "/opt/llama.cpp/bin/$b" "/usr/local/bin/$b"
        done
        echo "  설치 완료: $(llama-server --version 2>&1 | head -1)"
    else
        LLAMACPP_MANUAL=1
        rm -f /tmp/llama-cpp.tar.gz
        echo "  다운로드 또는 설치에 실패해 건너뜁니다."
    fi
}

# --- 재실행 / 동시 실행 가드 -------------------------------------------------
# [5]단계의 `uv venv --clear`는 기존 가상환경을 지운다. setup이 겹쳐 돌면 나중
# 프로세스가 먼저 돌던 설치의 환경을 삭제해 양쪽이 모두 깨지므로 한 번에 하나만 돈다.
if command -v flock > /dev/null 2>&1; then
    exec 9>/tmp/notolab-setup.lock
    if ! flock -n 9; then
        echo "다른 setup이 이미 실행 중입니다. 종료합니다."
        exit 0
    fi
fi

# 같은 과정이 이미 정상 설치돼 있으면 건드리지 않는다. 자동화가 완료 판정을 잘못해
# 재시도를 던져도 멀쩡한 환경(수강생이 직접 설치한 패키지 포함)이 날아가지 않는다.
# 실패로 끝난 환경(STATUS=failed)은 스킵하지 않고 다시 설치한다.
#
# 상태 파일만 보고 스킵하면 안 된다. .notolab-env는 /workspace(영구 볼륨)에 있고
# venv는 /tmp(컨테이너 로컬)에 있어서, 팟을 재시작하면 STATUS=ok만 남고 venv는
# 사라진다. 그 상태로 스킵하면 수강생에게는 venv도 ~/.bashrc 설정도 없는 환경만
# 남는다. 그래서 venv 실체가 살아 있는지까지 확인하고 스킵한다.
if [ "${NOTOLAB_FORCE:-0}" != "1" ] \
   && grep -q '^STATUS=ok$' "$STATE" 2>/dev/null \
   && grep -q "^COURSE=$COURSE$" "$STATE" 2>/dev/null \
   && [ -x /tmp/.venv/bin/python ]; then
    echo "이미 설치가 끝난 환경입니다 ($(grep '^INSTALLED_AT=' "$STATE" | cut -d= -f2-))."
    # 사전 빌드본을 설치했던 환경이면 llama.cpp만 이 스크립트의 버전으로 맞춘다.
    # venv와 수강생이 설치한 패키지는 건드리지 않는다. 직접 소스 빌드한 환경
    # (/opt/llama.cpp/build)은 bin/llama-server가 없으므로 손대지 않는다.
    if [ -x /opt/llama.cpp/bin/llama-server ]; then
        LLAMACPP_CURRENT=$(/opt/llama.cpp/bin/llama-server --version 2>&1 \
            | awk '/^version:/ {sub(/^v/, "", $2); print $2; exit}' || true)
        if [ "$LLAMACPP_CURRENT" != "$LLAMACPP_VERSION" ]; then
            echo "llama.cpp를 $LLAMACPP_VERSION 버전으로 다시 설치합니다 (현재: ${LLAMACPP_CURRENT:-확인 불가})."
            install_llamacpp
            [ "$LLAMACPP_MANUAL" = "1" ] && echo "  설치되어 있던 llama.cpp를 그대로 사용합니다."
        fi
    fi
    configure_jupyter_ui
    echo "다시 설치하려면: NOTOLAB_FORCE=1 bash setup_agent.sh"
    exit 0
fi

# 이 지점부터 .notolab-env는 "이번 실행의 결과"만 담는다.
# 파일이 있으면 곧 스크립트가 끝까지 돌았다는 뜻이 되도록, 먼저 지우고 시작한다.
rm -f "$STATE"

record_result() {
    rc=$?
    if [ -f "$STATE" ]; then return 0; fi
    mkdir -p /workspace/lab 2>/dev/null || true
    cat > "$STATE" <<EOF || echo "[STATE_WRITE_FAILED] $STATE" >&2
NOTOLAB_REF=$NOTOLAB_REF
COURSE=$COURSE
STATUS=failed
FAILED_STEP=$CURRENT_STEP
EXIT_CODE=$rc
INSTALLED_AT=$(date -Is)
EOF
    echo "[FAIL] $CURRENT_STEP/$TOTAL_STEPS 단계에서 중단되었습니다 (exit $rc)."
}
trap record_result EXIT

# 다른 프로세스(Claude Code 배치 설치 등)가 apt를 점유 중이면 즉시 실패하지 말고
# 최대 120초 dpkg 락을 대기한다. 이 스크립트의 모든 apt(nodesource/playwright 내부 호출 포함)에 적용된다.
mkdir -p /etc/apt/apt.conf.d && echo 'DPkg::Lock::Timeout "120";' > /etc/apt/apt.conf.d/99lock-timeout

step 1 "nvidia-smi 검사"
# nvidia-smi가 아예 없거나 행(hang)이면 출력이 비어 ERR! 검사를 그냥 통과한다.
# GPU가 죽었을 때 나타나는 전형적인 증상이므로 빈 출력도 실패로 본다.
SMI_OUT="$(timeout 60 nvidia-smi 2>/dev/null || true)"
if [ -z "$SMI_OUT" ]; then
    echo "nvidia-smi가 응답하지 않습니다. GPU나 드라이버 문제일 수 있으니 강사에게 문의하세요."
    exit 1
fi
if echo "$SMI_OUT" | grep -q "ERR!"; then
    echo "GPU 오류가 발생했습니다. 강사에게 문의하세요."
    exit 1
fi

step 2 "APT 일괄 설치 (pciutils, chromium, Node.js, Playwright Chrome)"
# ⚠️ 이 스크립트가 직접 부르는 apt 작업은 전부 이 단계에 모은다.
#    끝나면 [APT_DONE] 토큰을 출력하므로, Claude Code 배치 설치(apt 사용)는
#    그 토큰을 보고 시작하면 된다 (한글·이모지 문구는 SSH grep에 쓰지 말 것).
#    다만 [9]단계의 Ollama 설치 스크립트가 컨테이너 상태에 따라 내부에서 apt를
#    부를 수 있어, 위의 DPkg::Lock::Timeout이 안전망으로 남아 있다.
apt-get update -qq && apt-get install -y -qq pciutils chromium-browser > /dev/null 2>&1 \
    || apt-get install -y -qq pciutils chromium > /dev/null 2>&1
if ! command -v node > /dev/null 2>&1; then
    curl -fsSL --retry 3 --retry-delay 2 https://deb.nodesource.com/setup_22.x | bash - > /dev/null 2>&1
    apt-get install -y -qq nodejs > /dev/null 2>&1
fi
# Playwright MCP의 기본 채널은 chrome이며, apt로 설치한 chromium은 인식하지 않는다.
# chrome 채널은 --with-deps가 내부적으로 apt(google-chrome-stable + libs)를 쓰므로 이 블록에 둔다.
npx -y playwright install --with-deps chrome > /dev/null 2>&1
echo "  APT 설치가 끝났습니다. 이후 단계는 apt를 사용하지 않아 Claude Code를 병렬로 설치할 수 있습니다. [APT_DONE]"

step 3 "uv 설치"
curl -LsSf --retry 3 --retry-delay 2 https://astral.sh/uv/0.10.3/install.sh | sh > /dev/null 2>&1
if [ -f "$HOME/.local/bin/env" ]; then
    source "$HOME/.local/bin/env"
else
    export PATH="$HOME/.local/bin:$PATH"
fi
export UV_CACHE_DIR=/tmp/.uv-cache
if ! grep -qxF "# NotoLab 환경 설정" "$HOME/.bashrc" 2>/dev/null; then
cat >> ~/.bashrc <<'EOF'

# NotoLab 환경 설정
export UV_CACHE_DIR=/tmp/.uv-cache
export PIP_CACHE_DIR=/tmp/.pip-cache
export HF_HOME=/tmp/hf
export OLLAMA_CONTEXT_LENGTH=16384
export OLLAMA_KEEP_ALIVE=1200
if [ -f /tmp/.venv/bin/activate ]; then source /tmp/.venv/bin/activate; fi
EOF
fi

step 4 "lab 디렉토리 생성"
cd /workspace
mkdir -p lab
cd lab

step 5 "가상환경 생성 (/tmp/.venv, 로컬 디스크)"
if [ -d /tmp/.venv ]; then
    echo "  가상환경을 다시 생성합니다. 직접 설치한 패키지는 삭제됩니다."
fi
uv venv /tmp/.venv --seed --clear -q
ln -sfn /tmp/.venv .venv
source /tmp/.venv/bin/activate

step 6 "requirements 파일 다운로드 및 패키지 설치 (버전: $NOTOLAB_REF)"
rm -f requirements_agent.txt   # 이전 버전 스크립트가 남긴 파일
wget -qO requirements.txt \
"https://raw.githubusercontent.com/NotoriousH2/notolab_requirements_txt/$NOTOLAB_REF/requirements_agent.txt"
# 릴리스에 동봉된 lock이 있으면 그대로 설치해 수업 시점 환경을 재현한다.
# lock이 없거나 깨졌으면 manifest에서 다시 해석한다 (NOTOLAB_LOCK=0으로 강제 가능).
LOCK_URL="https://github.com/NotoriousH2/notolab_requirements_txt/releases/download/$NOTOLAB_REF/requirements-lock-agent.txt"
if [ "${NOTOLAB_LOCK:-1}" = "1" ] && curl -fsSL --retry 3 --retry-delay 2 "$LOCK_URL" -o requirements-lock-agent.txt 2>/dev/null; then
    echo "  lock 사용: requirements-lock-agent.txt ($NOTOLAB_REF)"
    INSTALL_SOURCE=lock
else
    echo "  lock 파일이 없어 패키지 목록에서 의존성을 다시 해석합니다."
    INSTALL_SOURCE=compile
    # 이전 실행이 남긴 lock 파일이 있으면 uv가 그 핀을 선호 버전으로 읽어
    # 옛 버전에 묶인다. -U로 무시해야 NOTOLAB_LOCK=0 탈출구가 실제로 새로 해석한다.
    uv pip compile requirements.txt -U -o requirements-lock-agent.txt -q
fi
uv pip install -r requirements-lock-agent.txt -q

step 7 "Jupyter 커널 등록 및 파일 브라우저 설정"
python -m ipykernel install --name "NotoLab" --display-name "NotoLab" > /dev/null 2>&1
configure_jupyter_ui

step 8 "llama.cpp 설치"
install_llamacpp

step 9 "Ollama 설치 (기존 강의자료 호환용)"
# Ollama는 보조 도구이므로 여기서 실패해도 전체 설치를 중단시키지 않는다.
# (install.sh는 set -eu로 돌고, 컨테이너에서 lsmod/dkms 분기에 걸리면 비0으로 끝난다)
if curl -fsSL --retry 3 --retry-delay 2 https://ollama.com/install.sh | sh > /dev/null 2>&1; then
    OLLAMA_STATE=ok
else
    OLLAMA_STATE=skipped
    echo "  Ollama 설치에 실패해 건너뜁니다. llama-server를 대신 사용할 수 있습니다."
fi

step 10 "AGENTS.md 생성"
cat > /workspace/lab/AGENTS.md <<'AGENTSEOF'
# Environment Context

- 가상환경: `/tmp/.venv` (심볼릭 링크: `/workspace/lab/.venv`)
- Jupyter 커널명: `NotoLab`

## 캐시 경로 규칙

`/workspace`는 FUSE 네트워크 스토리지이므로 대량 I/O를 피합니다.
캐시는 로컬 디스크(`/tmp`)를 사용하세요.

| 환경변수 | 경로 |
|----------|------|
| UV_CACHE_DIR | `/tmp/.uv-cache` |
| PIP_CACHE_DIR | `/tmp/.pip-cache` |
| HF_HOME | `/tmp/hf` |

## llama.cpp

`llama-server`는 `/opt/llama.cpp`에 설치되어 있습니다.
실행 파일은 `/usr/local/bin`에 링크되어 있습니다.

```bash
llama-server -hf <저장소>:<양자화> --alias <이름> --port 8080 -c 32768 -ngl auto --jinja
```

GGUF는 `HF_HOME`(`/tmp/hf/hub`)에 캐시됩니다.
다운로드한 모델은 `llama-server --cache-list`로 확인합니다.
배포 바이너리는 Compute Capability 8.6 이상 GPU 전용입니다.

## Ollama

Ollama는 기존 강의자료 호환용으로 함께 설치되어 있습니다.
새로 만드는 실습은 위의 `llama-server`를 사용하세요.
컨테이너에 systemd가 없으므로 데몬은 직접 실행해야 합니다.

```bash
ollama serve &
ollama pull <모델>
```

OpenAI 호환 엔드포인트는 `http://localhost:11434/v1`입니다.
컨텍스트 길이 16384, 모델 유지 시간 1200초가 `~/.bashrc`에 설정되어 있습니다.

## vLLM

vLLM은 가상환경에 직접 설치하지 말고 `uvx`로 실행하세요.

```bash
uvx vllm serve <model_name>
```

## Playwright MCP

브라우저는 `npx playwright install --with-deps chrome`으로 설치되어 있습니다.
컨테이너는 root로 실행되고 디스플레이가 없으므로 아래 두 플래그가 필요합니다.

```bash
npx @playwright/mcp@latest --headless --no-sandbox
```

MCP 설정 JSON에 등록할 때도 `args`에 `--headless`, `--no-sandbox`를 추가하세요.
AGENTSEOF

cat >> /workspace/lab/AGENTS.md <<EOF

## 이 환경의 버전

| 항목 | 값 |
|------|-----|
| 버전 | \`$NOTOLAB_REF\` |
| 패키지 출처 | \`$INSTALL_SOURCE\` |
| 설치 시각 | \`$(date -Is)\` |

패키지 출처의 값은 다음과 같습니다.

- \`lock\`: 릴리스에 동봉된 검증본을 그대로 설치함
- \`compile\`: 설치 시점에 의존성을 다시 해석함

같은 내용이 \`/workspace/lab/.notolab-env\`에도 있습니다.
EOF

echo "환경 설정이 완료되었습니다 (버전: $NOTOLAB_REF)."
echo "가상환경 활성화: source /tmp/.venv/bin/activate"

# NotoLab aliases
grep -qxF "alias lab='cd /workspace/lab'" "$HOME/.bashrc" || echo "alias lab='cd /workspace/lab'" >> "$HOME/.bashrc"
grep -qxF "alias gpu='watch -d -n 0.5 nvidia-smi'" "$HOME/.bashrc" || echo "alias gpu='watch -d -n 0.5 nvidia-smi'" >> "$HOME/.bashrc"
grep -qxF "alias gpus='watch -d -n 0.5 \"nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits; echo; nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits\"'" "$HOME/.bashrc" || echo "alias gpus='watch -d -n 0.5 \"nvidia-smi --query-gpu=index,name,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits; echo; nvidia-smi --query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits\"'" >> "$HOME/.bashrc"
grep -qxF "alias CLAUDE='IS_SANDBOX=1 claude --dangerously-skip-permissions'" "$HOME/.bashrc" || echo "alias CLAUDE='IS_SANDBOX=1 claude --dangerously-skip-permissions'" >> "$HOME/.bashrc"

if [ "$LLAMACPP_MANUAL" = "1" ]; then
    echo
    echo "[주의] llama.cpp가 자동으로 설치되지 않았습니다. 아래 명령으로 직접 빌드하세요."
    echo "    배포 바이너리는 Compute Capability 8.6 이상 GPU 전용입니다 (이 서버: ${MIN_CC:-확인 불가})."
    echo "    소스 빌드 (약 15분):"
    echo "      apt-get install -y build-essential cmake git libssl-dev"
    echo "      rm -rf /opt/llama.cpp && git clone --depth 1 --branch v${LLAMACPP_VERSION} https://github.com/ggml-org/llama.cpp /opt/llama.cpp"
    echo "      cd /opt/llama.cpp && cmake -B build -DCMAKE_BUILD_TYPE=Release -DGGML_CUDA=ON \\"
    echo "          -DCMAKE_CUDA_ARCHITECTURES=$MIN_CC -DCMAKE_BUILD_RPATH_USE_ORIGIN=ON"
    echo "      cmake --build build --config Release -j \$(nproc)"
    echo "      for b in llama-server llama-cli llama-bench llama-quantize; do ln -sf /opt/llama.cpp/build/bin/\$b /usr/local/bin/\$b; done"
fi

# 설치 결과를 컨테이너 안에 남긴다. startup으로 실행되면 stdout은 팟 로그로 가서
# 아무도 보지 않으므로, 나중에 버전과 lock 사용 여부를 확인할 수 있어야 한다.
# 이 파일이 있다는 것 자체가 "스크립트가 끝까지 돌았다"는 뜻이므로 맨 마지막에 쓴다.
# 자동화의 완료 판정도 단계 번호가 아니라 이 파일을 봐야 한다.
cat > "$STATE" <<EOF
NOTOLAB_REF=$NOTOLAB_REF
COURSE=$COURSE
STATUS=ok
INSTALL_SOURCE=$INSTALL_SOURCE
LLAMACPP=$([ "$LLAMACPP_MANUAL" = "1" ] && echo manual || echo ok)
OLLAMA=$OLLAMA_STATE
INSTALLED_AT=$(date -Is)
EOF
