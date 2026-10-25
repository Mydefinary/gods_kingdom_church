# 기도 (prayers)

기도 제목(`prayer_requests`: 공개 범위 나만/조/전체·종료일·응답 상태), 중보 응답 "기도했어요"(`prayer_intercessions`), 요일·시각 알림(`prayer_reminders`)을 관리한다. 알림 발송은 워커 스케줄러(`app/worker/scheduler.py`의 `dispatch_prayer_reminders`)가 `reminder_dispatches`로 멱등 처리한다(구현됨). 구현됨: 내 것 + 전체 공개 목록(승인 교인). TODO: 등록·수정 API, 조 공개 범위(내 조 판정), 중보 명단은 작성자만, 응답된 기도 전환, 조장 모아보기, 알림 CRUD.
