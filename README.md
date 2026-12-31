# NotoLab Requirements

Last Updated : 2026-12-25

NotoLab 강의 수강생을 위한 실습 환경 설치 파일 모음입니다.
NotoLab 컨테이너에서 스크립트 한 줄로 과정에 맞는 Python 환경을 구성합니다.

## 시작하기

수업에서는 RunPod 템플릿으로 NotoLab 컨테이너를 실행합니다.

- 수업용 RunPod 템플릿: https://console.runpod.io/deploy?template=lom3sqxgoc&ref=88shxnpk
- RunPod 가입: https://runpod.io?ref=88shxnpk

## 사용 방법

### 수업 시점 환경 그대로 (권장)

[릴리스 페이지](https://github.com/NotoriousH2/notolab_requirements_txt/releases)에서 수강한 시점의 버전을 엽니다.
과정에 맞는 `setup_*.sh`를 다운로드해 실행합니다.

```bash
bash setup_sllm.sh
```

GPU 컨테이너에서 검증한 조합을 그대로 설치하므로 몇 달 뒤에도 같은 환경이 구성됩니다.

### 최신 버전

`main`의 스크립트는 설치 시점에 의존성을 다시 해석합니다.

```bash
wget https://raw.githubusercontent.com/NotoriousH2/notolab_requirements_txt/main/setup_sllm.sh
bash setup_sllm.sh
```

### 과정별 스크립트

| 과정 | 스크립트 | Ollama | llama.cpp |
|------|----------|:------:|:---------:|
| [LLM 파인튜닝 마스터, 주요 예제로 배우는 LLM 응용 기술](https://m.multicampus.com/course/crsDetail?corsCd=FA01KR) | `setup_adv.sh` | | |
| [LLM 파인튜닝 마스터, 생성형 AI 기초부터 SFT, PEFT까지](https://m.multicampus.com/course/crsDetail?corsCd=FA01KP) | `setup_peft.sh` | O | O |
| [LLM 파인튜닝 마스터, sLLM 기반의 어플리케이션 만들기](https://m.multicampus.com/course/crsDetail?corsCd=FA01KQ) | `setup_sllm.sh` | O | O |
| AI Engineer Track 전문가 세션 | `setup_aieng.sh` | O | O |
| [LLM 마스터, LangGraph와 MCP로 AI Agent 개발하기](https://m.multicampus.com/course/crsDetail?corsCd=FA01KW) | `setup_agent.sh` | O | O |

링크가 걸린 과정 이름을 누르면 멀티캠퍼스 강의 소개 페이지가 열립니다.

## 설치 후

가상환경 `/tmp/.venv`가 `~/.bashrc`에서 자동으로 활성화됩니다.
설치한 패키지 목록은 `/workspace/lab/requirements.txt`에 있습니다.
Jupyter에서는 커널 `NotoLab`을 선택합니다.

```bash
source /tmp/.venv/bin/activate
```

파일 브라우저에는 `.env` 같은 숨김 파일도 표시됩니다.
setup이 끝난 뒤 브라우저를 새로고침하면 적용됩니다.
표시 여부는 View 메뉴의 Show Hidden Files로 바꿀 수 있습니다.

## 다시 실행할 때

설치가 끝난 환경에서 setup을 다시 실행하면 가상환경을 그대로 둡니다.
직접 `pip install`한 패키지도 유지됩니다.
llama.cpp는 스크립트의 버전과 다를 때만 다시 설치합니다.

가상환경은 컨테이너 로컬 디스크(`/tmp`)에 있어 Pod를 재시작하면 삭제됩니다.
이때는 setup이 처음부터 다시 설치하므로, 직접 설치한 패키지도 다시 설치해야 합니다.
설치가 끝난 환경을 처음부터 다시 설치하려면 `NOTOLAB_FORCE=1`을 붙입니다.

## 내 환경 확인하기

설치가 끝나면 `/workspace/lab/.notolab-env`에 결과가 기록됩니다.

```
NOTOLAB_REF=2026-11.2
COURSE=sLLM
STATUS=ok
INSTALL_SOURCE=lock
LLAMACPP=ok
OLLAMA=ok
INSTALLED_AT=2026-11-14T21:30:00+09:00
```

| INSTALL_SOURCE | 의미 |
|---|---|
| `lock` | 릴리스에 동봉된 검증본을 그대로 설치했습니다. 버전이 고정된 상태입니다. |
| `compile` | 설치 시점에 의존성을 다시 해석했습니다. `main` 스크립트에서는 이 값이 정상이며, 릴리스 스크립트에서 출력되면 버전 고정이 풀린 상태입니다. |

같은 내용이 `/workspace/lab/AGENTS.md` 끝에도 표로 들어갑니다.
`STATUS`가 `ok`면 설치가 끝난 것이고, `failed`면 `FAILED_STEP`에 적힌 단계에서 멈춘 것입니다.
파일이 아직 없으면 설치가 진행 중입니다.

## 환경변수

| 변수 | 기본값 | 용도 |
|---|---|---|
| `NOTOLAB_REF` | `main` | 패키지 목록을 받아올 버전. 릴리스 사본에는 해당 태그가 들어 있습니다. |
| `NOTOLAB_LOCK` | `1` | `0`이면 lock을 건너뛰고 설치 시점에 다시 해석합니다. |
| `NOTOLAB_FORCE` | `0` | `1`이면 이미 설치가 끝난 환경이어도 처음부터 다시 설치합니다. |

```bash
NOTOLAB_REF=2026-11.2 bash setup_sllm.sh
NOTOLAB_LOCK=0 bash setup_sllm.sh
NOTOLAB_FORCE=1 bash setup_sllm.sh
```

오래된 버전은 설치에 실패할 수 있습니다.
PyPI에서 패키지가 삭제되거나, 컨테이너 이미지의 드라이버가 CUDA 빌드와 맞지 않는 경우입니다.
이때는 최신 버전을 사용하거나 `NOTOLAB_LOCK=0`으로 의존성을 다시 해석하세요.

## 과정별 패키지 목록

| 패키지 목록 파일 | 용도 | CUDA |
|------------|------|------|
| requirements_adv.txt | LLM 파인튜닝 마스터, 주요 예제로 배우는 LLM 응용 기술 | 13.0 (cu130) |
| requirements_PEFT.txt | LLM 파인튜닝 마스터, 생성형 AI 기초부터 SFT, PEFT까지 | 13.0 (cu130) |
| requirements_sLLM.txt | LLM 파인튜닝 마스터, sLLM 기반의 어플리케이션 만들기 | 13.0 (cu130) |
| requirements_aieng.txt | AI Engineer Track 전문가 세션 | 13.0 (cu130) |
| requirements_agent.txt | LLM 마스터, LangGraph와 MCP로 AI Agent 개발하기 (MCP, Slack, 트레이싱, 브라우저 도구) | 해당 없음 (PyTorch 제외) |

`setup_adv.sh`, `setup_peft.sh`, `setup_sllm.sh`, `setup_aieng.sh`는 PyTorch의 CUDA 13.0 빌드(`cu130`)를 설치합니다.
`torch` 계열 세 패키지는 패키지 목록 맨 위의 `--index-url`이 가리키는 인덱스에서 설치됩니다.

```
--index-url https://download.pytorch.org/whl/cu130
```

수업용 RunPod 템플릿은 CUDA 13.0을 지원하므로 그대로 실행하면 됩니다.

드라이버가 CUDA 13.0을 지원하지 않으면 이 줄의 `cu130`을 지원하는 빌드로 바꿉니다.
`torch` 계열 버전도 그 빌드에 맞춰 함께 바꿉니다.
설치가 끝났는데 `torch.cuda.is_available()`이 `False`를 반환하면 여기를 먼저 확인하세요.

## vLLM 실행 예시

`setup_agent.sh`를 제외한 네 스크립트는 `vllm==0.35.0`을 가상환경에 함께 설치합니다.

```bash
vllm serve <model_name>
```

다른 버전으로 서빙할 때는 가상환경에 설치하지 말고 `uvx`로 따로 실행합니다.

```bash
uvx --python 3.12 --from vllm==<버전> vllm serve <model_name> \
  --max-model-len 16384 \
  --gpu-memory-utilization 0.5
```

## llama.cpp

`setup_peft.sh`, `setup_sllm.sh`, `setup_aieng.sh`, `setup_agent.sh`는 사전 빌드된 llama.cpp를 `/opt/llama.cpp`에 설치합니다.
실행 파일은 `/usr/local/bin`에 링크됩니다.

```bash
llama-server -hf <저장소>:<양자화> --alias <이름> --port 8080 -c 32768 -ngl auto --jinja
```

배포 바이너리는 Compute Capability 8.6 이상 GPU 전용입니다.
그보다 낮은 GPU에서는 설치를 건너뛰고 소스 빌드 방법을 출력합니다.
CPU 백엔드는 여러 변종이 함께 포함되어 있어 실행 시 CPU에 맞는 것이 선택됩니다.
AVX-512가 없는 CPU에서도 동작합니다.

## 참고 사항 (RunPod/NotoLab 환경 한정)

아래 내용은 RunPod 기반 NotoLab 컨테이너를 기준으로 합니다.

setup 스크립트는 `NOTOLAB_REF`가 가리키는 버전의 패키지 목록을 GitHub에서 다운로드해 설치합니다.
`main` 스크립트는 main 브랜치에 푸시된 패키지 목록을 사용합니다.

저장소 관리 규칙은 AGENTS.md를 참고하세요.

## 가상환경과 캐시를 `/tmp`에 두는 이유

RunPod에서 `/workspace`는 FUSE 네트워크 스토리지라, 작은 파일을 수만 개 쓰는 패키지 설치가 특히 느립니다.
가상환경은 `/tmp/.venv`에 만들고 `/workspace/lab/.venv` 심볼릭 링크로 연결합니다.
`UV_CACHE_DIR`과 `PIP_CACHE_DIR`, `HF_HOME`도 `/tmp` 아래를 가리킵니다.

RunPod이 아닌 환경에서는 이 전제가 성립하지 않습니다.
저장소가 한 종류뿐이라면 스크립트의 다음 부분에서 `/tmp` 경로를 영구 저장소 아래로 바꿔 사용하세요.

- `~/.bashrc`에 기록하는 환경변수 블록
- `uv venv` 호출과 `.venv` 심볼릭 링크
- 재실행 스킵 가드의 `/tmp/.venv/bin/python` 확인

## Unsloth

Unsloth는 실습할 때 `--no-deps`로 설치합니다.
