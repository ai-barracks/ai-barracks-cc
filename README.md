# 🎛️ AI Barracks CommandCenter 2

*배럭이 하나일 땐 CLI로 충분합니다. 둘 이상이 되는 순간, CommandCenter가 필요합니다.*

[AI Barracks](https://github.com/ai-barracks/ai-barracks)(`aib`)의 배럭을 한 화면에서 관제하는 macOS 네이티브 앱입니다. 여러 배럭에서 Claude Code와 Codex를 동시에 띄우고, 누가 무엇을 하고 있는지와 누가 나를 기다리는지 보고, 에이전트가 남긴 기록과 산출물을 읽고 고칩니다.

> 스타크래프트의 Command Center처럼, Barracks에서 유닛(에이전트)을 생산하고 Command Center에서 모든 것을 관제합니다.

![에이전트 4분할과 에이전트 목록](docs/screenshots/01-agents.png)

v2는 CommandCenter 1.x(Tauri + xterm.js)를 **Swift + [libghostty](https://github.com/ghostty-org/ghostty)** 로 처음부터 다시 만든 버전입니다. v1의 기능을 대부분 옮겼고(아직 일부만 옮긴 것은 아래 '알려진 제한'에 적었습니다), 터미널과 세션 유지를 새로 설계했습니다. CommandCenter 1.x의 소스는 [`v1` 브랜치](https://github.com/ai-barracks/ai-barracks-cc/tree/v1)에, 마지막 v1 릴리스는 [v1.6.1](https://github.com/ai-barracks/ai-barracks-cc/releases/tag/v1.6.1)에 있습니다.

| | v1.6.1 | **v2** |
|---|---|---|
| 앱 | Tauri(Rust + React 웹뷰) | SwiftUI 네이티브 |
| 터미널 엔진 | xterm.js | Ghostty |
| 출력이 쏟아지는 중 키 입력 지연(p95) | 240 ms (10만 줄 출력 중) | **16.7 ms** (100만 줄 출력 중) |
| 앱을 끄면 | 터미널 종료(출력만 디스크에 보관) | **세션이 살아 있음** — 다시 켜면 그대로 이어짐 |
| 한 배럭의 터미널 | 최대 4개 | **제한 없음**(화면엔 1·2·4칸, 나머지는 화면 밖에서 계속 실행) |

---

## 🏰 AI Barracks가 뭔가요?

> **에이전트의 기억을 프롬프트가 아니라 Git 저장소에 남긴다.**

`aib`는 프로젝트 폴더 하나를 **배럭(Barrack)** 으로 만듭니다. 배럭 안에서 Claude Code를 띄우든 Codex를 띄우든 세션은 같은 규칙으로 기록되고, 에이전트는 같은 지식을 읽습니다. DB도 서버도 없이 마크다운 파일과 Git이 에이전트의 장기 기억이 됩니다.

```
my-project/                  ← 배럭 (aib init)
├── SOUL.md                  🖋️ 에이전트 정체성: 이름·전문성·성격·원칙 (사용자가 정의)
├── RULES.md                 ♻️ 행동 규칙: 세션에서 배운 것이 쌓이고, 상한을 넘으면 오래된 것부터 은퇴 (Must Always / Must Never / Learned)
├── GROWTH.md                🖋️ 성장 트리거: 무엇을 발견하면 어디에 기록할지
├── agent.yaml               🔒 배럭 메타데이터 (aib 관리)
├── sessions/                📝 세션 실록: 세션마다 Task·Done·Check·Log·Decisions·Blockers, 종료 시 봉인
│   └── .live/               🟢 지금 상태: 작업 중 / 입력 대기 / 완료 (Claude hook, Codex는 켠 경우 hook이 기록)
├── wiki/                    📚 장기 지식: Index.md만 읽고 필요한 토픽만 골라 로딩
├── skills/<slug>/SKILL.md   🧪 배럭의 능력 (Anthropic Agent Skills 호환)
└── resources/council/       🗳️ 여러 LLM이 토론한 의사록
```

세션이 시작되면 hook이 세션 파일을 만들고, 에이전트는 끝의 정의(Done)와 확인 방법(Check)을 적은 뒤 작업하면서 Log와 결정을 남기고, 새로 알게 된 것을 Wiki와 RULES로 옮기고, 끝낼 때 확인 결과를 적습니다. 다음 세션은 **다른 CLI라도** 그 기록을 읽고 이어 갑니다. 자세한 개념은 [AI Barracks](https://github.com/ai-barracks/ai-barracks) 저장소에 있습니다.

### CLI는 엔진, CommandCenter는 조종석

```mermaid
flowchart LR
    subgraph CC["CommandCenter 2 (조종석)"]
        UI["Agents · Barrack · History · Files<br/>Rules · Wiki · Skills · Council · Git"]
        D["PTY 데몬<br/>(터미널 세션 소유)"]
    end
    subgraph B["배럭 (Git 저장소)"]
        F["SOUL · RULES · GROWTH · agent.yaml<br/>sessions/ · wiki/ · skills/"]
    end
    A["aib CLI (엔진)"]
    L["claude · codex"]
    UI -- "읽기 · 편집 · 감시" --> F
    UI -- "init · sync · start · council" --> A
    A -- "hook으로 기록" --> F
    D -- "실행" --> L
    L -- "작업 · 기록" --> F
```

CommandCenter는 배럭 파일을 직접 읽고, 사람이 고쳐도 되는 파일만 고칩니다. 배럭 생성·동기화·세션 시작처럼 상태를 바꾸는 일은 항상 `aib`에 맡깁니다. 그래서 CLI를 업그레이드하면 앱도 같은 규칙을 따르고, 둘이 따로 노는 일이 없습니다.

| 하고 싶은 일 | CLI만 쓸 때 | CommandCenter에서 |
|---|---|---|
| 여러 배럭의 에이전트 상황 보기 | 배럭마다 `cd` 하고 세션 파일 확인 | 사이드바의 **주의 · 작업 중** 한 줄과 배럭별 터미널 수 |
| Claude·Codex 병렬 작업 | Terminal 창·탭을 손으로 정리 | 배럭마다 분할 작업면과 **에이전트 목록**. 배럭을 바꾸면 그 배럭의 터미널로 |
| 앱·터미널을 닫았다 다시 열기 | 세션이 끊김 | PTY 데몬이 세션을 쥐고 있어 **그대로 이어짐** |
| 에이전트가 만든 문서 읽기 | Finder·에디터를 따로 열기 | **Files**(트리 + md 뷰어·편집), **Outputs**(터미널 옆 최근 문서) |
| SOUL·RULES·GROWTH 고치기 | 형식과 ownership 마커를 손으로 지킴 | **폼 에디터**. 편집 중 에이전트가 같은 파일을 고치면 저장 전에 알려 줌 |
| "그때 그 결정 어디 있었지?" | 배럭마다 `grep` | **⌘K** 하나로 모든 배럭의 세션·Wiki·Rules 검색 |
| `brew upgrade` 뒤 템플릿 맞추기 | 배럭마다 `aib sync` | 버전 표를 보고 **골라서 Sync**(미리보기 포함) |

---

## ✨ 기능 둘러보기

> 아래 화면은 모두 데모 배럭([`scripts/make-demo.sh`](scripts/make-demo.sh))에서 찍었습니다. 터미널 속 Claude Code와 `aib`는 실제 프로그램이고, Claude에는 요청 문구를 입력만 하고 보내지 않았습니다.

### 🤖 Agents: 여러 에이전트를 한 작업면에서

![에이전트 목록과 Outputs](docs/screenshots/02-workspace.png)

- **New Agent 막대**에서 Claude·Codex·Terminal·Council·학습 모드·깊게를 바로 시작합니다. 에이전트는 `aib start`로 실행되어 세션이 기록됩니다. `--skip-permissions`와 **병렬 에이전트**(이 세션은 나눌 수 있는 일을 서브에이전트로 동시에, aib 1.16)도 여기서 켜고, 모델은 설정의 모델 프로필이 새 세션에 적용됩니다.
- **분할**: 1칸 · 좌우 2칸 · 상하 2칸 · 4칸(⌘⌥1~4). 경계를 끌어 비율을 바꿉니다. 에이전트를 추가해도 분할은 사용자가 고른 대로 유지됩니다.
- **터미널 수 제한 없음**: 칸이 다 차면 새 터미널은 지금 칸에 뜨고, 밀린 터미널은 **화면 밖에서 계속 실행**됩니다. 칸 머리글의 제목을 누르면 그 칸에 보일 터미널을 고릅니다.
- **에이전트 목록**(왼쪽): 시작한 순서로 고정된 줄마다 상태 점, 에이전트가 화면 제목에 붙이는 작업 요약, aib 세션의 Task와 최근 Log, 칸 번호 또는 "화면 밖"이 보입니다(2초마다 갱신). 누르면 그 터미널로 갑니다. 2.6부터 세션의 Done·Check 칩(완료 기준이 있으면 "Done", 결과가 적히면 "Check 통과·실패·생략·미실시", 그 전에는 "Check 전")이 붙고, Claude가 계획 승인이나 질문 답을 기다리면 권한 확인처럼 주황 "입력 대기"가 됩니다(aib 1.10). 2.8부터 "모델: …" 줄로 그 에이전트가 쓰는 모델을 보여 줍니다(프로필, 없으면 Codex는 config.toml 모델). config.toml 모델이 계정 목록에 없으면 Codex를 띄울 때 한 번 알려 줍니다(aib 1.12).
- **문맥 크기 · 쉰 시간**: 목록의 상태 옆과 칸 머리글에 "문맥 182K · 12분 쉼"처럼 나옵니다. 문맥은 본 대화의 마지막 요청에 실린 토큰(새 입력 + 캐시 쓰기 + 캐시 읽기), 쉼은 그 뒤로 지난 시간입니다. 작업 중이면 크기만 나오고, 압축한 뒤에는 다음 요청까지 비워 둡니다. Barrack 화면의 세션 목록에도 나옵니다. Claude Code·Codex가 이 맥에 남기는 대화 기록의 끝부분만 읽습니다. Claude는 aib 1.17.1 이상에서 시작한 세션이어야 나오고, 모르면 아무것도 쓰지 않습니다.
- **이어받아 새로 시작**(문맥 크기 옆): 쉬고 있는 에이전트에는 이 단추가 나옵니다. 칸 머리글에서는 꺾인 화살표 아이콘입니다. 누르면 History의 Continue와 같은 인계 시트가 열리고, 이전 세션 요약과 근거를 확인한 뒤 같은 클라이언트의 새 대화로 이어 갑니다. 지금 대화는 닫지 않습니다. 대화 내용은 넘어가지 않습니다. `시작`은 세션 기록(`sessions/`)의 요약, 검색어, 고른 근거를 전달하고 `기존 방식`은 세션 기록 전체를 읽게 합니다. 시트의 Log에 최근 작업이 없으면 먼저 그 에이전트에게 적어 달라고 하세요. 완료·대기·입력 대기일 때 나오고, 작업 중이거나 정리하고 닫는 중이거나 문맥 크기를 모르면 나오지 않습니다. 시트를 연 사이 그 에이전트가 다시 일하기 시작하면 새 대화를 시작하지 않고 알려 줍니다. Codex는 `aib start`(aib 1.16 이상)로 띄운 것이어야 목록과 칸 머리글에 나오고, 그 밖의 Codex 세션과 `/new`로 새로 시작한 대화는 Barrack 화면의 세션 목록에서 이어받습니다. 앱이 언제 쓰라고 권하지는 않습니다.
- **정리하고 닫기**(⌘⇧W, 목록의 X, 칸 메뉴): 에이전트에게 세션 종료 절차("끝" — 기록 마무리, Growth Audit로 wiki·RULES.md 반영과 Wiki Extractions 작성)를 요청하고, aib가 그 턴이 끝났다고 알리면 터미널을 닫습니다. X로 바로 닫으면 aib 세션 기록(Status·Ended)은 닫히지만 에이전트가 하는 정리는 빠집니다. 작업 중이거나 입력을 기다리는 에이전트에는 보내지 않고, 기다리는 동안 ⌘⇧W를 다시 누르면 닫지 않습니다. Codex도 같습니다: aib의 Codex hook이 신뢰돼 있으면 Claude처럼 aib 상태로, 아직이면 Codex 자신의 대화 기록(`~/.codex/sessions`)에서 그 턴이 답을 남기고 끝난 것을 확인해 닫습니다(오류로 끝나거나 멈춘 턴이면 닫지 않고 알림). 턴 끝을 알 수 없는 에이전트에는 요청만 보내고, 이때는 "앱이 닫습니다"라고 말하지 않습니다.
- **Codex 상태**: aib 1.6.2의 `aib init`/`aib sync`가 Codex hook을 전역(`~/.codex/hooks.json`)으로 설치합니다. Codex에서 `/hooks`를 열어 `aib hook native codex`를 한 번 신뢰하면 모든 배럭의 Codex가 작업 중·입력 대기·완료로 보입니다. Codex를 띄우고 20초가 지나도 상태가 안 들어오면 앱이 신뢰 또는 설치 방법을 한 번 알려 줍니다.
- **Outputs**(오른쪽, ⌘⌥I): 배럭에서 최근 바뀐 문서를 터미널 옆에서 바로 렌더링해 봅니다.
- **세션 유지**: 터미널은 별도 PTY 데몬이 소유합니다. 앱을 끄거나 업데이트해도 에이전트는 계속 일하고, 다시 켜면 이전 화면을 재생한 뒤 이어 붙습니다. 닫은 터미널의 출력은 History → 터미널 출력에 보관됩니다. 데몬이 답하지 않거나 배럭이 목록에서 빠진 채로 켜도 돌던 세션은 끝내지 않고 알려 줍니다. 배럭을 다시 추가하고 앱을 다시 켜면 이어집니다.
- **Ghostty 터미널**: 출력이 쏟아지는 중에도 입력이 밀리지 않고, 창이나 칸 크기를 바꿔도 줄이 잘리지 않습니다. `aib start codex`가 쓰는 안쪽 터미널에도 크기 변경을 전달해 Codex 화면도 칸 크기를 따라갑니다. 한글 입력, ⌘V 붙여넣기, Quick Command, 출력 내보내기를 지원합니다.

### 🔔 주의 · 작업 중: 나를 기다리는 에이전트

![주의 · 작업 중 목록](docs/screenshots/03-attention.png)

사이드바 맨 위 한 줄이 **모든 배럭**의 aib 세션 상태를 요약합니다. 누르면 세션 목록이 펼쳐지고, 줄을 누르면 그 터미널(없으면 History의 세션 기록)로 갑니다. ⌘⇧A는 목록의 첫 항목으로 가고, 이미 보고 있으면 그다음으로 갑니다. 새로 주의가 필요해지면 macOS 알림이 작업 이름과 함께 뜨고, 누르면 그 세션으로 갑니다(2.14, 작업 이름은 설정 › 알림에서 끌 수 있고, 끄면 Stale 알림에도 나오지 않음).

| 구분 | 세는 것 |
|---|---|
| **주의** | 🟠 입력이나 승인을 기다리는 세션, 비정상 종료한 세션, 🟢 끝났는데 아직 확인하지 않은 세션(12시간 안) |
| **작업 중** | 🔵 지금 응답을 만들고 있는 세션 |
| 응답 없음 | 작업 중이었는데 3분 넘게 소식이 없는 세션(세지 않고 따로 표시) |

막 띄워 첫 요청을 기다리는 에이전트는 세지 않고 목록에 '대기'로 나옵니다.

상태는 aib hook이 `sessions/.live/`에 남긴 기록과 프로세스 생존 여부로 판정합니다(`aib`와 같은 규칙). Claude Code는 `aib init`으로 hook이 걸리고, Codex는 `aib hooks codex install`로 켠 배럭에서만 상태가 보입니다. hook이 없는 세션은 세지 않습니다. 사이드바 위에는 CommandCenter와 `aib` 버전이, Agents 옆과 배럭 옆에는 열린 터미널 수가 표시됩니다. 메뉴 막대 아이콘에도 같은 요약이 나옵니다.

### 📁 Files: 배럭의 산출물을 Finder처럼

![Files 트리와 md 뷰어](docs/screenshots/04-files.png)

- 배럭 폴더를 트리로 봅니다. 폴더가 먼저 오고, 폴더는 클릭이나 →/←로 여닫습니다. 숨김 파일은 눈 아이콘으로 켭니다.
- 정렬: 이름 · 수정한 날짜 · 만든 날짜, 오름차순/내림차순.
- 고른 파일은 옆에서 엽니다. 마크다운은 렌더링(표·코드 포함), 텍스트와 코드는 원문, 이미지와 PDF는 미리보기로 보여 줍니다.
- 마크다운과 텍스트는 **편집(⌘E) → 저장(⌘S)** 합니다. 편집하는 동안 다른 곳에서 파일이 바뀌면 덮어쓰기 전에 묻습니다. aib가 관리하는 파일(세션 기록, `docs/`, Wiki, `RULES.md`)은 읽기 전용입니다.
- ⋯ 메뉴: Finder에서 보기, 기본 앱으로 열기, 경로 복사.

### 🗺️ Barrack: 배럭 한 장 요약과 정비

![Barrack](docs/screenshots/05-barrack.png)

배럭 정보(설명, SOUL 요약, 세션·Wiki·규칙·Skills 수, aib 버전, 실행 중인 세션)와 상태 점검을 나란히 봅니다. 오른쪽 정보 패널에는 2.6부터 배럭의 목적과 실행 전 승인도 나옵니다. 점검 항목은 봉인 뒤 바뀐 세션 기록, 빈 세션 파일, 죽은 상태 기록과 멈춘 세션, Wiki 경고, Skills 연결 어긋남, 배럭 프로토콜 버전, 빠진 프로토콜 파일, 규칙 후보입니다(뒤의 둘은 2.6). 항목마다 그 자리에서 `aib` 명령으로 정리합니다. 2.9부터 정보 패널에 **템플릿 점검**(aib 1.13 `aib barracks audit`)이 나옵니다. 예전 aib로 만든 배럭이 지금 템플릿에서 쓰지 못하는 것(SOUL 목적·완료 기준, 확인 명령, 교정 정책, 조건 없는 규칙, Git 등)을 보여 주고, 항목마다 고치는 화면(Sync·SOUL·agent.yaml·Git)으로 보냅니다. 사람이 정할 빈 곳은 "에이전트에게 안 받기"로 Claude·Codex가 폴더를 읽고 안을 내면, 고른 안만 반영합니다. 2.10(aib 1.14)부터 최근 끝난 세션의 Done·Check 항목에 그중 aib가 확인 명령을 직접 돌린 세션 수("aib가 돌림")가 붙습니다. **배럭 골라서 Sync…**(⌘K)는 배럭별 버전 표를 보고 여러 배럭을 미리보기 후 한 번에 동기화합니다. 2.6부터 미리보기는 aib가 실제로 만들고 바꿀 파일 목록(`aib sync --dry-run --json`)이고, GROWTH.md 교정 정책 갱신은 배럭마다 고릅니다.

**배럭 추가**(2.6, aib 1.10.0): 새 폴더면 목적 한 줄·완료 기준·실행 전 승인(위험한 작업만 / 모든 실행 요청)·Claude 자동 메모리를 정하고, 에이전트가 세션 시작 때 받을 문장까지 미리 본 뒤 만듭니다. 이미 배럭인 폴더는 파일을 바꾸지 않고 목록에만 등록합니다. 2.9(aib 1.13)부터는 폴더에서 찾은 확인 명령 후보(`tests/run.sh`, `npm test`, `make test` 등)를 고를 수 있고, 어느 저장소에도 속하지 않은 폴더면 Git 저장소로 시작합니다. 2.14부터는 추가하기 전에, 그 폴더에서 작업하면 실행될 수 있는 것(hook, MCP 서버, 확인 명령, aib 1.17까지 쓰던 council 스크립트)을 이름만 보여 줍니다. 다 살펴볼 때까지 추가 단추는 잠기고, 5초가 넘으면 풀립니다(연결이 끊긴 네트워크 디스크에서는 창 자체가 멈출 수 있습니다). "만든 뒤 Claude와 함께 빈 곳 채우기"를 켜면 만든 직후 Claude가 목적·완료 기준·확인 명령 안을 냅니다. 처음 실행하면 이 맥의 새 배럭 기본값과 설치 상태(Claude·Codex, hook, 자동 메모리)를 한 번 묻습니다. `모든 실행 요청` 배럭에서 Claude는 plan mode로 시작하고 권한 건너뛰기는 잠기며, Codex는 안내만 할 수 있다는 것을 배럭마다 한 번 확인받습니다.

**토큰 사용량**(aib 1.19.0 이상): 사이드바 '배럭' 옆 막대 아이콘, ⌘K, 이동 메뉴에서 엽니다. 배럭마다 요청 수·새 입력·캐시 쓰기·캐시 읽기·출력을 본 대화, 서브에이전트, 교차 확인·council(aib 1.21.0 이상)로 나눠 나란히 보여 줍니다(7·14·30일). 배럭 밖 폴더, 모델별 캐시 상태, aib가 찾은 알림도 나옵니다. `aib usage --all --json`이 이 맥의 대화 기록에서 센 숫자이고, 모델을 부르지 않습니다. 처음에는 모든 기록을 읽어 15초쯤 걸리고 다음부터는 바뀐 것만 읽습니다. 앱의 다른 기능에 필요한 aib 버전은 그대로입니다.

### 🔍 ⌘K: 모든 배럭을 한 번에 검색

![⌘K 팔레트](docs/screenshots/06-palette.png)

모든 배럭의 세션 기록·Wiki·Rules와 앱 명령(새 에이전트, Council, `aib sync`·`wiki lint`, 배럭 추가, git, Quick Command, 화면 이동)을 한 상자에서 찾습니다. 결과를 고르면 그 문서나 화면으로 바로 갑니다.

### 📜 History: 세션 실록과 터미널 출력

| 세션 기록 | 터미널 출력 보관 |
|---|---|
| ![History](docs/screenshots/07-history.png) | ![터미널 출력 보관](docs/screenshots/08-terminal-archive.png) |

- 세션 파일을 Task · Log · Decisions · Corrections · Wiki Extractions로 나눠 보여 줍니다. 2.6부터 목록 줄과 세션 머리에 Done·Check 칩이 붙고, 끝난 세션에 Check 결과가 없으면 주황 "Check 없음"(aib 종료 검사의 경고와 같음)입니다. 목록은 클라이언트와 상관없이 최신순이고, 상태와 클라이언트로 거르고, 빈 세션은 숨깁니다.
- **검색 칸**으로 지난 세션을 찾습니다: 공백으로 나눈 단어가 모두 작업·세션 ID·기록 본문(Log·Decisions 등)에 있는 세션만 남고, 본문에서 찾은 단어는 그 줄을 행 아래에 보여 줍니다. 찾은 단어는 목록 줄과 기록 본문에 **청록 밑줄**로 표시되어 왜 걸렸는지 보입니다.
- **본문 찾기(⌘F)**: 기록(섹션 보기와 '원문' 모두)에서 구절을 찾아 **노랑**으로 칠하고, 지금 위치는 **주황**으로 보여 줍니다. Return·⌘G로 다음, ⇧Return·⇧⌘G로 이전, Esc로 닫습니다. 검색어 밑줄과 겹치면 칠은 찾기 것, 밑줄은 그대로라 둘 다 보입니다.
- **열린 곳**(2.13): 살아 있는 세션이면 이 앱의 칸인지, tmux의 어느 창인지, 어느 앱인지 보여 주고 그리로 갑니다. tmux는 이 앱의 새 칸에서 바로 붙고, 칸을 닫아도 안의 작업은 계속됩니다. Codex는 창이 서버 하나를 함께 써서 알 수 없을 때가 많고, 짐작한 것은 "추정"이라고 적습니다.
- **Continue**로 다른 CLI에서 그 세션을 이어받습니다(끝난 세션: Status 첫 단어가 completed·interrupted·done·closed·abandoned, 또는 `active`로 남았지만 이 맥에서 실행 중이 아닌 세션 — 재시작으로 종료 기록 없이 꺼진 경우). aib 1.7.0 이상이면 바로 시작하지 않고 **인계 시트**가 뜹니다: 이전 세션 요약, aib가 같은 배럭에서 고른 관련 근거(다른 시점의 결정·실패·반례 — 체크해서 넣고 빼기), 직접 추가할 파일, 현재 방식 대비 인계 크기. 시작하면 `aib handoff --write`로 만든 인계 파일을 새 에이전트가 먼저 읽습니다. aib가 그보다 낮거나 근거를 못 가져오면 예전처럼 세션 파일 전체를 읽게 하는 "기존 방식으로 이어가기"를 씁니다. 시트에서도 "기존 방식"을 고를 수 있습니다(2.5.2). 시트를 닫을 때 고른 것(시작·기존 방식·취소)은 배럭의 `sessions/.handoff/log.jsonl`에 한 줄로 남습니다(경로·프롬프트 없음, git에 올라가지 않음). 인계 시트가 실제로 쓰이는지 30일 뒤 판정하려는 실험입니다([docs/EXPERIMENTS.md](docs/EXPERIMENTS.md)). 왜 이렇게 만들었는지는 aib README의 [설계 노트: HyperHarness를 읽고 우리 식으로 바꾼 것](https://github.com/ai-barracks/ai-barracks#설계-노트-hyperharness를-읽고-우리-식으로-바꾼-것)에 있습니다. 시트에서 `skip-permissions`·병렬 에이전트를 고를 수 있고, 새 에이전트처럼 설정의 모델 프로필이 적용됩니다(2.12). 요약 맨 위에는 이전 세션의 Done·Check가 나옵니다(2.12.1, aib 1.16.1).
- **교차 확인**(2.8, aib 1.12): Done을 적은 세션의 머리에서 "교차 확인"을 누르면, 세션을 연 쪽이 아닌 클라이언트(Claude ↔ Codex)가 도구 없이 기록만 읽고 Done을 뒷받침하는지 판정합니다. 결과는 "교차 확인 충족·미충족·불분명" 칩으로 붙습니다(목록 줄에도, 말풍선에 빈 곳). 끝난 세션의 Check가 실패·미실시·없음이면 버튼이 주황입니다. 작업을 다시 돌리지 않고 기록만 읽어 판정하므로, 기록에 없는 것은 "불분명"으로 나옵니다. 결과는 배럭 `sessions/.checks/`에 남습니다. 왜 이렇게 만들었는지는 aib README의 [설계 노트: scaling-agents 보고서를 읽고 우리 식으로 바꾼 것](https://github.com/ai-barracks/ai-barracks#설계-노트-scaling-agents-보고서를-읽고-우리-식으로-바꾼-것)에 있습니다.
- **확인 명령 실행**(2.10, aib 1.14): agent.yaml에 확인 명령(`check`)이 있는 배럭이면 세션 머리에 "확인 명령 실행" 버튼이 있습니다. 누르면 aib가 그 명령을 직접 돌리고 종료 코드로 판정합니다(`aib check run`, 최대 10분). 진행 중인 세션이면 결과를 Check에 적고, 끝난 세션이면 세션 파일은 그대로 두고 실행 기록만 남깁니다. 기록은 명령 · 결과 · exit · 걸린 시간 한 줄과 접힌 "출력 끝"으로 보입니다. 에이전트가 끝날 때 직접 `aib check run`을 돌려도 같습니다. Check 줄이 aib가 적은 그대로면 Done·Check 칩에 **· aib**가 붙고(예: "Check 통과 · aib"), 아니면 말풍선에 "에이전트가 적은 결과(자기 신고)"라고 나옵니다. 교차 확인도 이 실행 기록을 에이전트의 Check보다 무겁게 봅니다. 왜 이렇게 만들었는지는 aib README의 [바깥 판정](https://github.com/ai-barracks/ai-barracks#바깥-판정-확인-명령은-aib가-돌린다-v114)에 있습니다.
- 종료 뒤 봉인과 달라진 세션 파일에는 경고가 뜹니다(`aib sessions seal`로 승인).
- 닫은 터미널의 출력은 텍스트로 보관되어 다시 읽고 배럭 `sessions/`로 내보낼 수 있습니다(14일 보관).

### ✏️ Rules: 구조를 깨지 않는 편집

| RULES.md | SOUL.md |
|---|---|
| ![RULES 편집](docs/screenshots/09-rules-list.png) | ![SOUL 폼](docs/screenshots/10-soul-form.png) |

`RULES.md`·`SOUL.md`·`GROWTH.md`·`agent.yaml`을 파일 형식에 맞춘 **폼**으로 편집합니다. 상단 배너가 파일의 ownership(직접 편집 / 자동 축적 / aib 관리)을 알려 주고, 저장하면 aib가 기대하는 마크다운 형식으로 돌아갑니다. 편집 중에 에이전트가 같은 파일을 고쳤다면 저장 전에 알려 주고, **내가 바꾼 섹션만 새 내용에 적용**해 양쪽 변경을 모두 남길 수 있습니다.

**규칙 후보**(2.6, aib 1.10.0): 서로 다른 두 세션(Claude·Codex 섞여도)에서 같은 취지의 교정을 받으면 Rules 목록 위에 "규칙 후보 N"이 뜹니다. 후보마다 근거(날짜·클라이언트·세션·요지 — 누르면 History의 그 세션), 비슷한 기존 규칙, 종류(반복 / 이미 규칙이 있는데 또 나옴 / 반대 방향)를 보고, 문장을 다듬어 600B·RULES 상한 경고와 적용 조건이 없다는 경고(2.8, aib 1.12)를 확인한 뒤 **채택**(RULES.md Learned에 출처 세션과 함께 한 줄), **이번만 넘기기**, **기각**합니다. 규칙은 사용자가 채택할 때만 생깁니다. 사이드바의 Rules 옆 숫자가 기다리는 후보 수입니다. SOUL 폼에는 목적(Purpose)·완료 기준(Done Criteria), agent.yaml 폼에는 실행 전 승인(`approval`)과 확인 명령(`check`, 2.9 · aib 1.13)이 있습니다.

### 📚 Wiki · 🗳️ Council · 🧪 Skills · 🌿 Git

| Wiki | Council |
|---|---|
| ![Wiki](docs/screenshots/11-wiki.png) | ![Council](docs/screenshots/12-council.png) |
| **Skills** | **Git** |
| ![Skills](docs/screenshots/13-skills.png) | ![Git](docs/screenshots/15-git.png) |

- **Wiki**: Index.md의 토픽·요약·갱신일 순서대로 보여 주고, 아래에 최근 변경을 보여 줍니다. 본문은 렌더링해서 읽습니다. **검색 칸**은 공백으로 나눈 단어가 모두 이름·요약·갱신일·본문에 있는 토픽만 남기고(본문에서 찾은 단어는 그 줄을 행 아래에 표시), **정렬 메뉴**로 Index 순서·이름 오름차순/내림차순·날짜 최신순/오래된순을 고릅니다. 검색한 단어는 본문에 청록 밑줄로 표시되고, 찾기 막대가 닫혀 있을 때 ↑↓로 그 위치를 하나씩 옮겨 다닙니다.
- **본문 찾기(⌘F)**: Rules·Wiki·Council 문서를 읽는 동안 ⌘F로 구절을 찾습니다(노랑, 지금 위치 주황 + 테두리, ⌘G·Return 다음, ⇧⌘G 이전). 굵게·코드·링크가 끼어 있어도 한 문단 안이면 이어서 찾고(`` `aibcc`는 ``을 "aibcc는"으로), 문단 안 줄바꿈은 공백 한 칸으로 봅니다. 대소문자는 무시합니다.
- **Council**: 여러 LLM이 한 주제를 토론하게 하고(`aib council`, ⌘⇧C), 의사록을 읽습니다.
- **학습 모드**(2.7, aib 1.11 이상): 배우고 싶은 주제를 적으면(⌘⇧L, ⌘K, New Agent 막대, 에이전트 메뉴) 새 칸의 Claude나 Codex가 정답 대신 질문으로 가르치기 시작합니다. 배럭 기본 스킬 `learning-mode`를 첫 요청으로 부르고(`/learning-mode 주제`, Codex는 `$learning-mode 주제`), "그냥 알려줘"라고 하면 바로 답하고 "학습 모드 끝"으로 마칩니다. 대화 중에 "가르쳐줘", "퀴즈 내줘"라고 해도 켜집니다. 스킬이 없는 배럭(aib 1.11 전)에서는 시작이 막히고 `aib sync`를 안내합니다.
- **깊게 시작**(2.11, aib 1.15 이상, 실험 E5): 할 일을 적으면(⌘K "깊게 시작", New Agent 막대의 "깊게") 새 칸의 Claude나 Codex가 바로 손대지 않고, 먼저 전문가라면 더 할 일·출발할 원자료·쓸 도구·맞았음을 보여 줄 바깥 판정을 답합니다. 그다음 요청을 더 깊은 버전으로 다시 써서 보여 주고, 채택·일부만·원래대로를 고른 뒤 진행합니다. 배럭 기본 스킬 `deepen`을 첫 요청으로 부릅니다(`/deepen 할 일`, Codex는 `$deepen 할 일`). 대화 중에 "깊게 해줘", "더 깊은 버전으로"라고 해도 켜집니다. 스킬이 없는 배럭(aib 1.15 전)에서는 시작이 막히고 `aib sync`를 안내합니다. 단축키는 실험 판정 뒤에 정합니다.
- **병렬 에이전트**(2.12, aib 1.16 이상): New Agent 막대·새 에이전트·이어하기에서 켜면, 그 세션에 "나눌 수 있는 조사·구현·검토는 서브에이전트로 동시에" 하라는 요청을 넣고 시작합니다. 요청이지 강제가 아니고, 사용량이 더 빨리 줄 수 있습니다. 기본은 꺼짐입니다.
  - **‘깊게’와 함께 쓰려면** New Agent 막대에서 켠 뒤 ‘깊게’를 누르세요. ⌘N 창에서만 켠 값은 ‘깊게’에 적용되지 않습니다. Codex에 이미 `developer_instructions` 설정이 있으면 aib는 경고하고 병렬 지시를 생략합니다.
  - **선택 후 위임**(aib 1.19.1 이상): 제안을 고를 때까지 기다렸다가 고른 범위 안에서 독립적인 일을 다시 묻지 않고 동시에 맡기도록 요청합니다. 기존 배럭은 aib 업데이트 후 Sync로 기본 `deepen` 스킬을 갱신하세요. 직접 편집한 사본은 유지됩니다.
- **Skills**: `skills/<slug>/SKILL.md` 카탈로그입니다. frontmatter 폼과 본문 에디터로 만들고, 고치고, 이름을 바꾸고, 지웁니다([편집 화면](docs/screenshots/14-skill-editor.png)). 저장하면 `aib sync`가 Claude·Codex 연결을 다시 만듭니다. 형식이 깨진 스킬에는 경고가 붙습니다. aib 기본 스킬(council·learning-mode)에는 aib가 계속 갱신하는지, 직접 고쳐서 갱신하지 않는지가 한 줄로 보입니다(2.7, aib 1.11).
- **Git**: 브랜치, 변경 파일, 최근 커밋을 봅니다. 배럭이 저장소의 하위 폴더여도 **배럭 경로만** 보여 주고 커밋·push합니다. Git 저장소가 아닌 배럭에는 **Git 저장소 만들기** 버튼이 나옵니다(2.9, 커밋 없이 `git init`, 다른 저장소 안이면 만들지 않음). 2.14부터 이 화면을 여는 것만으로는 저장소 설정에 적힌 명령(fsmonitor, 서명 확인, hook, submodule 안의 필터, 부분 복제의 내려받기)이 실행되지 않습니다. 끌 수 없는 `filter.*` 명령이 저장소 설정에 있으면 이름을 보여 주고 먼저 묻습니다. 커밋·push·변경 보기는 직접 누르는 일이라 평소처럼 실행됩니다.
- **자동 커밋·push**(2.15, aib 1.20 이상): Git 화면에서 배럭마다 커밋 주기와 push 주기를 따로 고릅니다(끔·15분·30분·1시간·3시간·6시간·12시간·하루). 처음은 둘 다 꺼져 있습니다. 설정과 실행은 모두 aib가 맡고 앱에는 타이머가 없습니다. 주기를 골라도 **예약을 설치해야 실행되고**, 설치되지 않았으면 그렇다고 알려 주고 `예약 설치…`를 보여 줍니다(예약은 이 맥의 모든 배럭이 함께 쓰는 하나입니다). 자동 커밋은 올리지 않습니다. 다만 같은 브랜치에 자동 push가 켜져 있으면 그때 함께 올라갑니다. push를 켜거나 주기를 바꿀 때는 올릴 곳을 먼저 확인합니다. 세션 기록(`sessions/`)도 올라가고, 저장소를 다른 배럭·폴더와 함께 쓰면 그쪽 커밋도 올라갑니다. 고른 remote에 아직 이 브랜치가 없으면 첫 push는 직접 합니다. 멈추면 이유가 나오고, 비밀일 수 있는 파일 때문이면 파일 이름도 나옵니다.

### ⚙️ 그 밖에

| 새 에이전트(⌘N) | 배럭 추가 |
|---|---|
| ![새 에이전트](docs/screenshots/16-new-agent.png) | ![배럭 추가](docs/screenshots/17-add-barrack.png) |
| **다크 모드** | **설정** |
| ![다크 모드](docs/screenshots/18-workspace-dark.png) | ![설정](docs/screenshots/20-settings.png) |

- **배럭 추가·제거**: 폴더를 고르면 `aib init`과 `aib sync`로 배럭을 만들고 등록합니다.
- **모델 프로필**: Claude·Codex별 모델과 추론 강도를 저장해 새 세션에 적용합니다.
- **Quick Command**: 자주 쓰는 명령을 이름·폴더와 함께 저장해 새 터미널에서 실행합니다.
- **예약 활성화**: 정해진 시각에 짧은 요청을 보내는 기능입니다(기본 꺼짐, 켜기 전에 비용 고지). v1과 같은 파일·잠금을 써서 두 앱이 함께 켜져 있어도 한 번만 실행됩니다.
- **v1 설정 가져오기**: v1의 Quick Command, 터미널 글꼴·커서·줄 간격, 모델 프로필을 읽어 옵니다(v1 파일은 건드리지 않음).
- 라이트/다크 모드([Barrack 다크](docs/screenshots/19-barrack-dark.png)), 메뉴 막대 아이콘, 터미널 글꼴·크기·줄 간격·커서 설정.

### ⌨️ 단축키: 원하는 키로 바꿔 쓰기

![설정 › 단축키](docs/screenshots/21-shortcuts.png)

설정(⌘,) › 단축키에서 칸을 누르고 새 조합을 누르면 바뀝니다. 키 **위치**로 동작해 한/영 입력 상태와 상관없이 같은 키가 먹습니다. ⌘가 없는 조합, macOS·편집 기본 키(⌘Q·⌘C·⌘V·⌘S 등), 이미 다른 기능에 쓰는 키는 이유를 보여 주고 받지 않습니다. 메뉴(에이전트·레이아웃·이동)에도 지금 키가 표시됩니다.

| 기능 | 기본 키 | 기능 | 기본 키 |
|---|---|---|---|
| 명령·검색 | ⌘K | 다음 / 이전 칸 | ⌘] / ⌘[ |
| 새 에이전트 · 새 터미널 | ⌘N · ⌘T | 1칸 · 좌우 · 상하 · 4칸 | ⌥⌘1~4 |
| **정리하고 닫기** | ⇧⌘W | Outputs · 에이전트 목록 | ⌥⌘I · ⌥⌘L |
| 다음 주의 항목 · Council · 학습 모드 | ⇧⌘A · ⇧⌘C · ⇧⌘L | Barrack·Agents·History·Files·Rules·Wiki·Skills·Council·Git | ⌘1~⌘9 |
| 터미널 닫기 · 완료 모두 확인 | (없음) | 다음 / 이전 배럭 | ⌥⌘↓ / ⌥⌘↑ |
| 본문 찾기 (읽는 문서·History 기록) | ⌘F | 다음 / 이전 찾기 | ⌘G·Return / ⇧⌘G·⇧Return |

---

## 🚀 설치

**요구 사항**

- Apple Silicon Mac, macOS 14 이상
- [`aib`](https://github.com/ai-barracks/ai-barracks) CLI 1.6.0 이상(**1.22.0 권장** — 2.15의 자동 커밋·push는 1.20.0부터(낮으면 안내만 나옴), 이어하기 창의 Done·Check는 1.16.1부터, 2.12의 병렬 에이전트는 1.16.0부터, 2.11의 깊게 시작은 1.15.0부터, 2.10의 확인 명령 실행과 "· aib" 칩은 1.14.0부터, 2.9의 템플릿 점검·확인 명령·새 배럭의 확인 명령 후보와 Git 시작은 1.13.0부터, 2.8의 교차 확인·Codex 설정 모델 확인·규칙 적용 조건 경고는 1.12.0부터(1.12.1은 응답 없는 클라이언트에서 `aib doctor`가 멈추지 않음), 2.7의 학습 모드와 기본 스킬 갱신 상태는 1.11.0부터, 2.6의 배럭 만들기 옵션·등록·Sync 차이·규칙 후보·관련 기록 찾기 스위치는 1.10.0부터(1.9.0은 따로 출시되지 않음, 낮으면 예전 방식), 세션 Done·Check와 RULES 상한은 1.8.0부터, History › Continue 인계 시트는 1.7.0부터, 앱이 터미널과 같은 claude·codex를 찾고 없으면 설치를 묻는 것, Codex hook 전역 설치, `aib update`)과 등록된 배럭 하나 이상. 새 맥에서는 `aib doctor`로 aib가 실행할 claude·codex와 hook 상태를 먼저 확인하세요. 새 aib가 나오면 사이드바의 aib 버전 아래에 업데이트 버튼이 나옵니다
  ```bash
  brew tap ai-barracks/ai-barracks
  brew install ai-barracks/ai-barracks/ai-barracks
  cd ~/my-project && aib init
  ```
- 쓰려는 에이전트 CLI(Claude Code · Codex 중 쓰는 것만). 2.2.1부터 앱은 **터미널과 같은 PATH**(`~/.zshrc`까지 반영)로 에이전트와 aib를 실행해, 터미널에서 쓰는 그 claude·codex를 씁니다. 없으면 aib 1.6.2가 에이전트 칸 안에서 설치할지 묻습니다(공식 방법, `aib install <claude|codex>`와 같음)
- **Gemini는 2.0에서 뺐습니다.** Google이 2026-06-18부터 개인 계정(무료·AI Pro·Ultra)의 Gemini CLI를 [Antigravity CLI로 전환](https://developers.googleblog.com/an-important-update-transitioning-gemini-cli-to-antigravity-cli/)했기 때문입니다. 전에 기록된 Gemini 세션은 History에서 그대로 보고 Claude·Codex로 이어받을 수 있고, 업데이트 전에 띄워 둔 Gemini 터미널도 그대로 복원됩니다. 배럭 추가는 aib init이 설정하는 Claude Code와 Codex CLI(`~/.codex/hooks.json`, 끌 수 있음)의 hook을 안내하며, aib 1.21.0 이하이거나 버전을 읽지 못하면 aib init이 이 둘 외에 다른 CLI의 전역 hook도 바꿀 수 있다는 데 동의해야 진행됩니다.

**설치**

1. [Releases](https://github.com/ai-barracks/ai-barracks-cc/releases)에서 `AI-Barracks-CommandCenter-<버전>.dmg`를 받아 `SHA256SUMS`와 대조합니다.
2. DMG를 열어 앱을 `/Applications`로 끌어 놓습니다.
3. ad-hoc 서명(Apple 공증 없음)이라 처음 한 번은 격리 속성을 지웁니다.
   ```bash
   xattr -cr "/Applications/AI Barracks CommandCenter 2.app"
   ```

앱을 열면 `~/.aib/barracks.json`에 등록된 배럭이 사이드바에 나타납니다.

**업데이트**: 2.2.0부터는 앱이 직접 합니다. 새 릴리스가 나오면 사이드바 버전 줄에 `vX.Y.Z 업데이트` 버튼이 뜨고, 누르면 내려받기 → `SHA256SUMS` 대조 → 번들 ID·버전·서명 확인 → 앱 교체 → 다시 시작까지 한 번에 합니다(`xattr`도 필요 없음). 열린 에이전트·터미널은 PTY 데몬이 유지하므로 업데이트 중에도 계속 실행되고, 다시 켜지면 그대로 이어집니다. 확인은 앱을 켤 때와 하루 한 번이고(설정 › 업데이트에서 끌 수 있음), 메뉴 **CommandCenter 2 › 업데이트 확인…**으로 바로 볼 수도 있습니다. 확인은 GitHub API로 하며, `gh`에 로그인해 있으면(또는 `GH_TOKEN`·`GITHUB_TOKEN`) 그 토큰을 써 요청 한도(토큰 없이 시간당 60회)에 잘 걸리지 않고, 걸리면 다시 확인할 시각을 알려 줍니다. 이전 버전 하나는 `~/Library/Application Support/CommandCenter2/updates/previous/`에 남습니다. 2.1.0 이하에서는 한 번만 위 방법으로 2.2.0 이상을 설치하세요.

**aib 업데이트**(2.2.1): 같은 때 GitHub의 최신 aib 릴리스도 확인해, 설치된 aib(`aib version`)보다 새로우면 사이드바 aib 버전 아래에 `aib X 업데이트` 버튼이 뜹니다. 누르면 터미널 칸에서 `aib update`가 묻고 Homebrew로 업데이트합니다(aib 1.6.1 이하는 `aib update`가 없어 Homebrew 명령을 바로 실행). 끝나면 배럭을 새 aib에 맞추라는 "Sync" 알림이 이어집니다.

![업데이트 제안](docs/screenshots/22-update.png)

**v1과 함께 쓰기**: v2는 번들 ID가 달라(`com.aibarracks.commandcenter2`) v1 옆에 나란히 설치되고, 설정과 터미널 세션이 섞이지 않습니다. 같은 배럭 문서를 두 앱에서 동시에 편집하지는 마세요. 데이터 위치와 제거 방법은 [docs/INSTALL.md](docs/INSTALL.md)에 있습니다.

> **처음 Claude Code·Codex를 띄우는 폴더**에서는 그 CLI가 폴더를 신뢰할지 묻습니다. 앱 안 터미널에서 그대로 답하면 됩니다. Codex는 aib hook을 처음 만날 때 `/hooks`에서 한 번 신뢰해야 상태가 보입니다.

---

## 🏗️ 구조

```mermaid
flowchart TB
    App["CommandCenter 2.app<br/>SwiftUI · AppKit · Ghostty 터미널 렌더러"]
    Daemon["AIBCCPtyDaemon<br/>PTY · 출력 버퍼 (앱과 별도 프로세스)"]
    AIB["aib CLI"]
    Files["배럭 파일<br/>sessions/ · wiki/ · RULES.md …"]
    Agents["claude · codex · shell"]
    App -- "Unix 소켓 (붙었다 떨어짐)" --> Daemon
    Daemon -- "소유 · 실행" --> Agents
    App -- "init · sync · start · council" --> AIB
    AIB -- "hook" --> Files
    Agents -- "기록" --> Files
    App -- "읽기 · 감시 · 편집" --> Files
```

- **앱**: SwiftUI + AppKit. 터미널은 libghostty(Ghostty의 터미널 엔진)로 그립니다.
- **PTY 데몬**: 터미널 프로세스를 소유하고 출력을 버퍼링합니다. 앱은 소켓으로 붙었다 떨어질 뿐이라, 앱이 재시작해도 에이전트는 멈추지 않습니다. 열린 터미널이 없으면 5분 뒤 스스로 꺼집니다.
- **배럭 파일이 기준**: 앱은 자체 DB 없이 배럭 파일을 읽고, 바뀌면 다시 읽습니다. 상태를 바꾸는 작업은 `aib`에 맡깁니다.

---

## 🎯 확인한 것만 냅니다

에이전트와 함께 만들면 기능은 빨리 늘어납니다. 그래서 CommandCenter는 **얼마나 만들었나보다 무엇을 확인했나**를 출시 기준으로 둡니다. Addy Osmani의 에세이 ["Your Ambition is your Agent's Bottleneck"](https://x.com/addyosmani/article/2128026328871952420)(2026-12-02)를 aib에 반영한 [설계 노트](https://github.com/ai-barracks/ai-barracks#설계-노트-osmani-에세이를-읽고-우리-식으로-바꾼-것)와 같은 생각입니다.

- **기능마다 검사 ID**: 화면·기능마다 자체 검사(`--selftest`, 예: Continue 기록은 HO-05)가 있고, 출시 빌드는 unit·agents·integration·입력·선택 검사를 모두 통과해야 냅니다. 버그는 먼저 실패하는 테스트를 넣고 고칩니다.
- **커밋마다 다른 모델의 리뷰**: 비자명한 커밋은 Codex가 리뷰하고, 릴리스 노트에 "리뷰된 커밋 N/M"과 생략 사유를 적습니다.
- **실험은 판정일과 함께**: 쓰일지 모르는 기능은 [실험 등록부](docs/EXPERIMENTS.md)에 유지 기준과 판정일을 먼저 적고, 기본값은 제거입니다(연장은 한 번만). 지금은 Continue 인계 시트(E1), 세션 Done·Check(E2, aib 1.8.0), IMPOSSIBLE.md(E3), 새 요청마다 관련 기록 찾기(E4, aib 1.10, 기본 끔), 이어받아 새로 시작(E6)이 올라 있습니다.
- **자동화가 판정할 수 없는 것은 사람 검사로**: 한글 입력기 조합처럼 합성 입력으로 재현할 수 없는 항목은 [사람 검사 목록](docs/DEVELOPMENT.md#사람-검사-5분-자동화로-판정할-수-없는-항목)에 남겨 둡니다.

---

## 🛠️ 소스에서 빌드

Xcode 없이 Command Line Tools만으로 빌드합니다.

```bash
git clone https://github.com/ai-barracks/ai-barracks-cc.git
cd ai-barracks-cc
VERSION_LABEL=2.0.0 VARIANT=release ./scripts/package-app.sh   # dist/release/AI Barracks CommandCenter 2.app
./scripts/make-dmg.sh                                          # DMG + SHA-256
```

- 자체 테스트(`--selftest`), PTY 데몬 smoke, 앱 재실행 세션 유지 테스트, 판정 기준: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)
- 릴리스 절차와 버전별 검증 기록: [docs/RELEASE.md](docs/RELEASE.md), 변경 내역: [CHANGELOG.md](CHANGELOG.md)
- 이 README의 화면 다시 찍기: `scripts/make-demo.sh`로 데모 배럭을 만들고, 앱을 `AIB_REGISTRY=/tmp/aibcc-demo/barracks.json`과 `--selftest-only=showcase`로 실행(`scripts/capture-watcher.sh`를 함께 실행)한 뒤 `scripts/showcase-compose.py <실행 폴더>`

## ⚠️ 알려진 제한

- Apple 공증이 없는 ad-hoc 서명입니다(위 `xattr` 단계 필요). arm64 빌드만 배포합니다.
- v1에서 일부만 옮긴 것([docs/PARITY.md](docs/PARITY.md) P06~P08): 실행 중 출력은 데몬 메모리에만 있고 터미널을 닫거나 프로그램이 끝날 때 보관됩니다(v1은 약 1초마다 디스크에 저장). 보관한 출력은 텍스트로만 다시 보고(색 재현 없음), 보관된 터미널의 폴더에서 새 셸을 바로 열 수 없습니다. v1 설정은 Quick Command·글꼴 크기·줄 간격·커서·모델 프로필만 가져오고, 글꼴 이름·테마·터미널 목록·v1 보관 기록은 가져오지 않습니다.
- 터미널을 넓혀도 Claude·Codex가 이미 출력한 대화는 그때 폭으로 줄바꿈된 채 남습니다.
- 인계 시트의 근거 검색은 단어 겹침과 배럭의 동의어 표(`wiki/Aliases.md`) 기반이라, 표에 없는 표현은 놓칠 수 있습니다(시트의 "근거 직접 추가"로 보완).
- Continue 선택 기록(실험 E1)은 aib의 잠금을 따르지만, aib끼리 잠금을 회수하다 생기는 경합은 aib 잠금 방식 자체의 한계라 그 한 줄이 빠질 수 있습니다. 원자적 이름 바꾸기(`RENAME_EXCL`)를 지원하지 않는 볼륨(일부 네트워크 볼륨)에 있는 배럭에서는 기록이 남지 않습니다.
- 그 밖의 항목은 [docs/known-issues.md](docs/known-issues.md)에 있습니다.

## 🔗 관련 프로젝트

| 프로젝트 | 역할 |
|---|---|
| [ai-barracks](https://github.com/ai-barracks/ai-barracks) | AI Barracks CLI(`aib`): 엔진, 이 앱의 전제 조건 |
| [Ghostty](https://github.com/ghostty-org/ghostty) · [libghostty-spm](https://github.com/Lakr233/libghostty-spm) | 터미널 엔진과 Swift 패키지 |
| [open-gitagent](https://github.com/open-gitagent/gitagent) | 호환되는 에이전트 정체성 표준 |

## 📜 License

[MIT](https://opensource.org/license/mit)

<div align="center">

**Your barracks deserve a cockpit.**
*배럭에는 조종석이 필요합니다.*

[🐛 버그 제보](https://github.com/ai-barracks/ai-barracks-cc/issues) · [🏰 AI Barracks CLI](https://github.com/ai-barracks/ai-barracks)

</div>
