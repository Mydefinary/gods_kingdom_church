import 'package:flutter/material.dart';

/// 공개 메뉴 5개(benchmark 5.1, PRD FR-WEB-02) — Flutter 웹 비로그인 첫 화면의 상단 메뉴.
///
/// 하위 항목은 화면당 6개 이내 규칙을 따른다. 지금은 화면 골격만 있고
/// 콘텐츠는 서버(공개 API)가 생기면 연결한다.
class PublicMenu {
  const PublicMenu({
    required this.path,
    required this.title,
    required this.subItems,
    required this.icon,
  });

  final String path;
  final String title;
  final List<String> subItems;
  final IconData icon;
}

const publicMenus = <PublicMenu>[
  PublicMenu(
    path: '/about',
    title: '교회 소개',
    subItems: ['인사말', '비전', '섬기는 사람들', '예배 시간', '오시는 길', '새가족 안내'],
    icon: Icons.church_outlined,
  ),
  PublicMenu(
    path: '/history',
    title: '10년의 기록',
    subItems: ['연도별 타임라인', '행사 앨범', '주요 순간', '감사 인사'],
    icon: Icons.photo_library_outlined,
  ),
  PublicMenu(
    path: '/worship',
    title: '예배와 말씀',
    subItems: ['설교 영상', '주보', '찬양'],
    icon: Icons.menu_book_outlined,
  ),
  PublicMenu(
    path: '/community',
    title: '공동체',
    subItems: ['조 모임 소개', '학생부', '나눔'],
    icon: Icons.groups_outlined,
  ),
  PublicMenu(
    path: '/news',
    title: '소식',
    subItems: ['공지', '행사 일정', '최근 갤러리'],
    icon: Icons.campaign_outlined,
  ),
];

/// 공개 메뉴 경로 집합 — 라우터 redirect가 "비로그인 허용 경로" 판정에 쓴다.
final publicMenuPaths = {for (final m in publicMenus) m.path};

/// 공개 메뉴의 기본 진입 경로(웹 루트 `/`가 여기로 간다).
const publicHomePath = '/about';
