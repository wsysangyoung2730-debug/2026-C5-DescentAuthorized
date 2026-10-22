# 2026-10-22 자동 검증 기록

## 검증 대상과 환경

- 최종 앱 코드: `fa55d94` — `688eb72`의 전투 수명 보존·회귀검증, `75239b1`의 카메라 정지·재개, `fa55d94`의 문 열림 재개를 포함한다.
- Xcode **27.1 (27A9275)**. 이전 기록의 Xcode 27.0과 구분한다.
- Release 앱 빌드: **iOS Simulator SDK 27.1**, arm64, 코드 서명 비활성화, `generic/platform=iOS Simulator`.
- 독립 lifecycle 검증: 같은 Xcode의 macOS Swift 컴파일러로 실행했다. `xcrun --sdk macosx --show-sdk-version`의 확인값은 **27.0**이다. iOS Simulator SDK 27.1과 혼동하지 않는다.
- GameSessionStore와 검증 스크립트는 `688eb72`에 포함되었으며, 이후 `fa55d94`까지 해당 파일은 변경되지 않았다.

## 전투 상태 수명 회귀검증

실제 `GameSessionStore.swift`, Core 소스, 씬 식별자·설명자를 직접 컴파일했다. 저장소는 `InMemoryGameSaveStore`를 사용하며, 사용하지 않는 Game Center reporting 프로토콜 경계만 검증 파일에서 선언한다. UI나 네트워크를 실행하지 않는다.

| 시나리오 | 확인 사항 | 결과 |
| --- | --- | --- |
| 공격 도중 정지·복귀 | 정지 중 표시 HP·전투 단계·진행·eventSequence·이벤트가 유지되고, 복귀하면 적 턴이 한 번 완료됨 | 5/5 통과 |
| 시작 전 정지 및 반복 정지 | 정지 상태에서 시작한 공격이 진행되지 않고, 복귀 후 재정지해도 기존 타이머가 이벤트를 발행하지 않음 | 5/5 통과 |
| 실제 전투 화면 이탈 | 예약 작업·표시 스냅샷·공격 상태를 취소하고, 새 전투에는 정지 상태가 남지 않음 | 5/5 통과 |
| 보스 처치 대기 정지·복귀 | 승리 표시 후 정지해도 처치 대기와 전투 장면을 유지하고, 복귀한 뒤 처치 후 대화 장면으로 진행함 | 5/5 통과 |

최종 검증은 **4개 시나리오 × 5회 연속 성공**했다. 최초 성공 실행은 [lifecycle.log](lifecycle.log), 같은 바이너리의 추가 4회 실행은 [repeats.log](repeats.log)에 보관했다. 반복 로그에는 각 원본 경로와 SHA-256을 기록했다. 저장소의 로그 사본은 행 끝 공백과 마지막 빈 줄만 정리했으며, 기록된 SHA-256은 원본 파일 기준이다.

앞선 초기 실행에서는 첫 두 시나리오가 통과한 뒤 세 번째 시나리오의 전투 완료 대기에서 **1회 시간 초과**가 발생했다. 이후 실패 시 `suspended`, 남은 지연, 예약 단계 등을 출력하도록 진단을 보강했으며, 앱 코드를 추가 변경하거나 대기 제한 5초를 늘리지 않은 상태에서 5회 연속 통과했다. 최초 시간 초과의 원인은 **미확정**이며 부하 문제로 단정하지 않는다. 최초 실패는 도구 실행 결과에서 관찰되었으나 당시 내부 상태를 포함하는 별도 원본 로그는 보존하지 못했다. 이 문서와 성공 로그가 그 실패의 원인을 입증하거나 해결 완료를 뜻하지는 않는다.

재실행:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  bash scripts/verify_combat_session_lifecycle.sh
```

빌드 산출물과 모듈 캐시를 보존하려면 `C5_LIFECYCLE_BUILD_DIR`에 별도 임시 디렉터리를 지정한다. 기본 실행은 종료 시 임시 산출물을 정리한다.

## Release 빌드와 번들 검사

[build-summary.txt](build-summary.txt)에 실제 `/tmp/c5-release-20261022-build.log`에서 발췌한 빌드 명령·SDK·경고·`BUILD SUCCEEDED`, 원본 SHA-256 및 `/tmp/c5-release-20261022-bundle-check.txt`의 출력을 기록했다.

- 최종 `fa55d94` 앱 Release Simulator 빌드 성공.
- 번들 검사 **8/8 통과**: 한국어 기본 언어, iPad 전용, 기존 전체 화면, 현대적 윈도우 지원, 단일 공유 게임 세션, iPad 네 방향 회전, 경과 시간 API 사유, 로컬 설정 API 사유.
- 기존 `/tmp/c5-release-20261018-build` DerivedData 경로를 재사용했지만, 기록된 실제 빌드 실행은 **2026-10-22**, SDK는 **27.1**이다.

## 남아 있는 경고와 검증 한계

- lifecycle 컴파일: `Generated/RealityAssetIDs.swift`의 `setDoorOpen`에서 기존 main-actor 관련 경고 **4개**(`findEntity` 호출 2개, `isEnabled` 변경 2개). 컴파일 실패는 없었다.
- Release 빌드: 기존 Swift 경고 **8개**(RealityKit deprecated API 5개, 미사용 값·불변 가능 변수 3개)와 `AppIntents.framework` 의존성이 없어 메타데이터 추출을 건너뛰었다는 경고 **1개**. 자세한 위치와 원문은 빌드 요약에 보존했다.
- 위 lifecycle 검증은 상태 저장소와 예약 작업의 검증이다. **SwiftUI fullScreenCover의 실제 등장·사라짐 콜백, 설정 버튼 조작, 카메라·몬스터·문 모션, 화면 크기 변경의 실제 표시 검증을 대체하지 않는다.** 화면 검증 결과는 별도로 기록해야 한다.
- 이번 기록에는 **신규 iOS 실기기용 archive, 배포 서명, 업로드 또는 App Store 심사 검증이 없다.** Simulator Release 빌드 성공을 배포 archive 성공으로 해석하지 않는다.
- 개인정보처리방침 공개 게시와 지원 URL은 기존 지시대로 보류 상태이다.
