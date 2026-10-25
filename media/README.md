# media — 행사 사진·영상 목록표

**이 폴더에는 목록표만 커밋합니다.** 사진·영상 원본은 외장하드 → NAS `church/00_원본/YYYY/YYYY-MM-DD_행사명/`에 보관하며 저장소에 넣지 않습니다(`.gitignore`로 차단).

- 담당: 최영균(영상·이미지 취합)
- 목록표: `행사목록.csv` — 헤더 `date,event,folder,count,source`
  - `date` 행사일(YYYY-MM-DD), `event` 행사명, `folder` NAS 폴더 경로, `count` 파일 수, `source` 출처(외장하드/휴대폰/촬영자 등)
- 파일명 규칙: `YYYY-MM-DD_행사명_NN.jpg` (예: `2026-05-05_어린이날행사_01.jpg`). 한글 가능, 특수문자 금지, 행사명은 짧게, 번호는 두 자리 이상.
- 얼굴이 보이는 사진은 초상권 동의가 전제이고, 업로드 시 EXIF(GPS)는 제거됩니다.
