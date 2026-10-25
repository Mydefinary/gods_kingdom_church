# 교인 명부 (members)

교인 단위(`members`)와 역할(`roles`·`member_roles`)을 관리하고, 계정(`users.approval_status`·`users.member_id`)의 가입 승인 큐를 처리한다. 역할은 기본 5종(visitor/member/deacon/pastor/sysadmin)과 보조 2종(leader/clerk)이며 다중 부여된다. 정회원은 역할이 아니라 `members.is_full_member` 플래그다. 전화번호·주소·생년월일 전체 컬럼은 두지 않는다(생일은 월·일만). 역할 검사는 `app/api/deps.py`의 `require_roles(...)`를 쓴다. 구현됨: 목록, 내 정보, 역할표, 승인 큐 목록·승인·거절(+`/{user_id}/approve|reject` 별칭, 감사 로그 기록). TODO: 역할 회수·정회원 지정 API(FR-ADM-03), 생일 본인 입력, 교적부 화면용 CRUD·엑셀 가져오기/내보내기(P2), 열람 감사 로그.
