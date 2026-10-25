# 주보 (bulletins)

주일 날짜별 주보 메타(`bulletins`: 연·주차, 추출 텍스트, tsvector 전문 검색 색인, 공개 범위)를 관리한다. PDF 파일은 `media_assets(kind='pdf', bulletin_id)`로 둔다. 구현됨: 목록(비로그인은 공개 주보만, 연도 필터). TODO: PDF 업로드·텍스트 추출·검색(FR-BUL-01~03), NAS `20_주보/YYYY/` 미러 큐 적재, 과거 주보 일괄 적재(FR-BUL-04), 게시 푸시(FR-BUL-05).
