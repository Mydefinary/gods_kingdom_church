# 행사 앨범·타임라인 (church_events)

행사 앨범(`church_events`), 10년 타임라인(`timeline_items`), 사진·영상·PDF 자산 메타(`media_assets`: 서버 스토리지 경로·NAS 원본 경로·SHA-256·촬영일·공개 범위·초상권 동의·mirror_status)을 관리한다. 구현됨: 행사 목록(비로그인은 public만), 게시된 타임라인 목록. TODO: 업로드(EXIF/GPS 제거·WebP·썸네일), 얼굴 사진 동의 확인, 게시 중단 요청, 초기 일괄 적재 스크립트 연동(FR-EVT-08), 관리자 CRUD.
