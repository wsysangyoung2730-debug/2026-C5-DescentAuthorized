# 2026-10-23 자동 검증

브랜치: `fix/#214-ipad-window-accessibility`. 검증 대상 코드: `1539c62`.
서명·업로드·원격 푸시·병합은 수행하지 않았다. 개인정보처리방침 공개 게시와 지원 URL은 기존 보류 범위를 유지한다.

## 이번 수정

| 커밋 | 해결한 문제 |
| --- | --- |
| `0ecdf5f` | 설정 화면이 하강문 입력 화면을 가릴 때 실패·재시도 작업이 취소되어 복구되지 않는 경로를 수정했다. 실패·낙하·복구 카메라와 대기는 실제 진행 가능한 시간만 사용한다. |
| `fb67c50` | 백그라운드에서 렌더링 프레임이 없더라도 그 시간이 공격·발사체 모션 진행 시간에 합산되지 않게 했다. |
| `a88907e` | 일시정지된 전투 중 튜토리얼 초기화·재시작·건너뛰기가 공격 표시 상태를 취소하지 않게 했다. 튜토리얼 정보만 표시 스냅샷에 동기화한다. |
| `1539c62` | 장시간 대기하는 하강 작업이 오래된 화면 환경 값을 붙잡지 않도록 정지 상태를 별도 상태 값으로 동기화했다. |

## 결과

| 검사 | 결과 | 근거 |
| --- | --- | --- |
| Core 전체 테스트 | 281개, 실패 0 | [core-tests.log](core-tests.log) |
| 하강 대기 시간·정지·무효화·취소 테스트 | 4개 통과, 전체 281개에 포함 | [descent-recovery-tests.log](descent-recovery-tests.log) |
| 전투 활성 시간 테스트 | 5개 통과, 전체 281개에 포함 | `CombatPresentationClockTests` 및 전체 로그 |
| 실제 GameSessionStore 상태 검증 | 5개 통과 | [session-lifecycle.log](session-lifecycle.log) |
| 회귀 재현 | 수정 전 튜토리얼 초기화가 정지된 공격을 폐기한다는 assertion 실패; 수정 후 통과 | [tutorial-reset-before.log](tutorial-reset-before.log) |
| Release arm64 Simulator 빌드 | 성공 | [build-summary.txt](build-summary.txt) |
| unsigned device Release archive | 성공 | [build-summary.txt](build-summary.txt) |
| Simulator 번들 검사 | 8/8 통과 | [simulator-bundle.txt](simulator-bundle.txt) |
| Device 번들 검사 | 8/8 통과 | [device-bundle.txt](device-bundle.txt) |
| Device Reality 리소스 대조 | 2,972개 경로와 SHA-256 일치, 누락·추가·불일치 0 | [device-inspection.json](device-inspection.json) |
| 합성 저장 파일 | 4개 저장·복원·정규화 및 다음 전이 검사 통과 | [fixtures/results.txt](fixtures/results.txt) |

전체 테스트는 `swift test`의 XCTest 281개 결과를 기준으로 한다. 로그 마지막 별도 Swift Testing 실행의 `0 tests`는 이 결과를 대체하지 않는다. 상태 검증 스크립트는 렌더링·SwiftUI cover 콜백을 검증하지 않으며 화면 검증 결과는 [manual-checks.md](manual-checks.md)에 구분했다. 이전 10월 22일 검증에서 한 번 발생한 lifecycle timeout의 원인은 확정하지 않았으며, 이번 통과로 그 기록을 삭제하지 않는다.

## 빌드 환경과 한계

- Xcode 27.1 (`27A9275`), SDK 27.1, `CODE_SIGNING_ALLOWED=NO`.
- 시뮬레이터 앱: `/tmp/c5-release-20261018-build/Build/Products/Release-iphonesimulator/DescentAuthorized.app`.
- 새 기기용 아카이브: `/tmp/c5-release-20261023.xcarchive`.
- 설치된 QA 앱 실행 파일과 시뮬레이터 빌드 실행 파일 SHA-256 일치: `70f427cf755306d66e49228bc655d555b26f5f8179eaf264f78035e96a64d41d`.
- 기기용 앱: `com.wsysangyoung.DescentAuthorized`, 버전 `0.1.0 (1)`, 최소 iPadOS 18.0, 3,000개 파일 / 1,599,489,348 bytes. 이 크기는 로컬 번들의 압축 전 크기이며 App Store 다운로드 크기가 아니다.
- 기존 Swift 경고 8개와 AppIntents 메타데이터 경고가 남아 있다. macOS 상태 검증 harness에는 별도로 기존 생성 코드 actor isolation 경고 4개가 있다.
- 선택한 DEBUG preview 문자열 5종은 기기용 실행 파일에 없었다. 이는 전체 private API 검사를 뜻하지 않는다.
- 실제 기기 설치·성능·Pencil·오디오, Game Center 실제 서버, 서명, TestFlight, App Store Connect 검증은 미완료다.
- 로그 사본은 행 끝 공백을 정리했다. `build-summary.txt`의 SHA-256은 `/tmp` 원본 빌드 로그 기준이다.

합성 저장 파일은 실제 진행 전체를 플레이한 증거가 아니다. 생성 시점 HEAD와 생성 절차, 실행 경로는 [fixtures/README.txt](fixtures/README.txt)에 있다. 재실행 시 `build.sh`와 `main.swift`의 임시 출력 경로를 현재 환경에 맞춘다.
