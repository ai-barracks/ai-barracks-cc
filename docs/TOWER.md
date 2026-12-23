# aibtw (AI Barracks Tower)

배럭들을 감독하는 두 번째 앱. CommandCenter가 직접 일하는 곳이라면, aibtw는 돌아왔을 때 보는 곳이다. 둘은 나란히 설치되고 같은 aib를 읽는다.

## 화면 하나, 순서 셋

1. **결정할 것**: 에이전트가 적은 질문 가운데 답 기록이 없는 것, 그리고 지금 입력을 기다리는 세션. 확인을 눌러도 답이 적힐 때까지 남는다.
2. **마지막 확인 뒤 달라진 것**: 결과, 받은 답, 하지 않기로 한 것, 아직 확인하지 못한 것. 표식이 없는 세션은 마지막 기록 한 줄로 나온다.
3. **지금**: 열려 있는 세션의 수. 펼치면 하나씩 보인다.

## 지키는 것

- **"승인됨"이라고 하지 않는다.** 앱이 아는 것은 "에이전트가 답을 받았다고 적었다"까지다. 모든 줄에 누가 말했는지 붙인다.
- **답은 대화에서 한다.** 앱은 답을 받지도, 명령을 돌리지도 않는다. "답 머리말 복사"로 어느 질문의 답인지만 알려 준다.
- **일하러 갈 때는 CommandCenter로 간다.** "세션으로 가기"가 `aibcc://session` 링크로 그 세션을 연다. CommandCenter 2.13부터이고, 낮으면 앱만 앞으로 나온다.
- **읽기만 한다.** 앱이 쓰는 것은 본 항목의 목록(`~/Library/Application Support/aibtw/seen.json`)과, 사용자가 "켜기"를 눌렀을 때의 `aib defaults set items on`뿐이다.
- **해석은 aib가 한다.** 앱은 `aib items --all --json`만 읽는다. 세션 파일을 직접 해석하지 않는다.

필요한 aib는 1.17.0이다. 낮으면 안내만 보인다.

## 만들기와 확인

```bash
./scripts/package-tower.sh                       # dist/tower/aibtw-dev.app
VARIANT=release ./scripts/package-tower.sh       # dist/tower/AI Barracks Tower.app
AIBTower --selftest                              # 화면 뒤의 규칙 (창 없음)
AIBTower --read                                  # 지금 읽히는 것의 수
AIBTower --snapshot out.png [--light] [--open]   # 예시 자료로 화면을 그림
```

버전은 `TOWER_VERSION`이다. CommandCenter의 `VERSION`과 따로 간다. 두 앱이 함께 쓰는 코드는 `Sources/AIBShared`에 있다.

## 출시

```bash
VARIANT=release ./scripts/package-tower.sh && ./scripts/make-dmg.sh tower
gh release create tower-v<버전> --verify-tag --latest=false …
```

태그는 `tower-v<버전>`이고 **"latest"로 표시하지 않는다**. CommandCenter의 업데이트 확인이 이 저장소의 latest 릴리스를 읽기 때문에, 표시하면 그 확인이 깨진다.

## 변경 내역

- **0.1.0**(2026-12-23): 첫 판. 화면 하나와 순서 셋, 출처 표시, "세션으로 가기", "답 머리말 복사".

## 실험

aib의 실험 E6과 함께 판정한다([RFC v1.17](https://github.com/ai-barracks/ai-barracks/blob/main/docs/rfcs/v1.17-items.md) §5). 유지되지 않으면 `Sources/AIBTower`, `scripts/package-tower.sh`, `TOWER_VERSION`, `Packaging/TowerIcon.icns`를 지운다.

첫 판에 없는 것: 터미널, 앱 안에서 답하기, 일 만들기·합치기, 모델을 불러 요약하기, "검증 완료" 배지.
