# 재개용 합성 저장

QA 전용 fixture이며 사용자 저장의 사본이 아니다. 실제 전체 층 완주를 의미하지 않는다.

- `floor09-records-preparation.json`: 이번 9층 전투 검증의 시작 상태. 앱의 저장 검증·복원 통과.
- `floor01-investigation.json`: 1층 입구까지 해금한 준비 상태. 저장 검증·복원 통과, 새 게임 교체 승인 UI는 미검증.
- `unsupported-version-999.json`: 위 1층 fixture의 버전만 999로 변경. 검증기가 unsupportedVersion으로 거부함을 확인. 복구 안내 이후 교체 승인 UI는 미검증.

적용 시 C5 전용 QA 시뮬레이터의 앱을 종료하고 기존 QA 저장을 별도 백업한 뒤 진행한다. 사용자의 실제 기기 저장을 대체하지 않는다. 현재 사용한 QA 기기는 `C5 Release Audit 214`이다. 이후 실제 실행 시 컨테이너 경로는 다시 조회한다.
