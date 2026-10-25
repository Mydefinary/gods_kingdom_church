# AI 행정 도우미 (ai_admin)

RAG 문서 청크(`ai_documents`: 출처·공개 범위 public/member/full_member·bge-m3 1024차원 pgvector 임베딩)를 관리한다. LLM 호출은 `app/agent/llm.py`의 제공자 추상화(Ollama 기본 + Claude 폴백)를 쓴다. 구현됨: 출처별 청크 수(시스템 관리자), `POST /ask`는 501 스텁. TODO(Phase 3): 색인 파이프라인, 권한별 검색 필터(FR-AI-05, 교적·재정 색인 제외), 출처 링크 답변, 주보·행사 안내문 초안.
