import 'package:flutter/material.dart';

import '../i18n/locale_controller.dart';

/// 알림·일정·생일 시각 계산의 기준이 되는 IANA 타임존 목록과 선택 UI.
///
/// 가입 화면과 프로필 화면이 함께 재사용한다(단일 출처).
/// key = IANA id(예: 'Asia/Seoul'), value = 사람이 읽는 한국어 라벨.
/// 주요 도시 위주로 전 지역을 폭넓게 커버한다. 서버는 zoneinfo로 임의의
/// 유효한 IANA 값을 검증하므로, 여기 없는 값이 와도 서버는 받아들인다.
const Map<String, String> kTimezones = <String, String>{
  // 한국·일본 우선 노출.
  'Asia/Seoul': '서울 (KST)',
  'Asia/Tokyo': '도쿄 (JST)',
  // 아시아.
  'Asia/Shanghai': '상하이/베이징 (CST)',
  'Asia/Hong_Kong': '홍콩',
  'Asia/Taipei': '타이베이',
  'Asia/Singapore': '싱가포르',
  'Asia/Kuala_Lumpur': '쿠알라룸푸르',
  'Asia/Bangkok': '방콕',
  'Asia/Jakarta': '자카르타',
  'Asia/Manila': '마닐라',
  'Asia/Ho_Chi_Minh': '호치민',
  'Asia/Kolkata': '인도 (콜카타)',
  'Asia/Dhaka': '다카',
  'Asia/Karachi': '카라치',
  'Asia/Dubai': '두바이',
  'Asia/Tehran': '테헤란',
  'Asia/Jerusalem': '예루살렘',
  'Asia/Riyadh': '리야드',
  'Asia/Almaty': '알마티',
  'Asia/Yekaterinburg': '예카테린부르크',
  // 유럽.
  'Europe/London': '런던 (GMT/BST)',
  'Europe/Dublin': '더블린',
  'Europe/Lisbon': '리스본',
  'Europe/Paris': '파리',
  'Europe/Madrid': '마드리드',
  'Europe/Berlin': '베를린',
  'Europe/Rome': '로마',
  'Europe/Amsterdam': '암스테르담',
  'Europe/Zurich': '취리히',
  'Europe/Stockholm': '스톡홀름',
  'Europe/Warsaw': '바르샤바',
  'Europe/Athens': '아테네',
  'Europe/Istanbul': '이스탄불',
  'Europe/Moscow': '모스크바',
  'Europe/Kyiv': '키이우',
  // 아프리카.
  'Africa/Cairo': '카이로',
  'Africa/Johannesburg': '요하네스버그',
  'Africa/Lagos': '라고스',
  'Africa/Nairobi': '나이로비',
  'Africa/Casablanca': '카사블랑카',
  // 북·중미.
  'America/New_York': '뉴욕 (ET)',
  'America/Chicago': '시카고 (CT)',
  'America/Denver': '덴버 (MT)',
  'America/Phoenix': '피닉스 (MST)',
  'America/Los_Angeles': 'LA (PT)',
  'America/Anchorage': '앵커리지',
  'America/Toronto': '토론토',
  'America/Vancouver': '밴쿠버',
  'America/Mexico_City': '멕시코시티',
  // 남미.
  'America/Sao_Paulo': '상파울루',
  'America/Argentina/Buenos_Aires': '부에노스아이레스',
  'America/Bogota': '보고타',
  'America/Santiago': '산티아고',
  'America/Lima': '리마',
  // 오세아니아.
  'Australia/Sydney': '시드니',
  'Australia/Perth': '퍼스',
  'Australia/Adelaide': '애들레이드',
  'Pacific/Auckland': '오클랜드',
  'Pacific/Honolulu': '호놀룰루',
  'Pacific/Guam': '괌',
  // 기준.
  'UTC': 'UTC',
};

/// 기본 타임존(미선택·미인식 값일 때 폴백).
const String kDefaultTimezone = 'Asia/Seoul';

/// 주어진 IANA id를 한국어 라벨로. 목록에 없으면 id를 그대로 표시.
String timezoneLabel(String? tz) {
  if (tz == null || tz.isEmpty) return kTimezones[kDefaultTimezone]!;
  return kTimezones[tz] ?? tz;
}

/// 목록에 있는 값이면 그대로, 아니면 기본값으로 정규화.
String normalizeTimezone(String? tz) =>
    (tz != null && kTimezones.containsKey(tz)) ? tz : kDefaultTimezone;

/// 타임존 선택 다이얼로그를 띄우고 선택된 IANA id를 반환(취소 시 null).
///
/// 검색창으로 도시/지역/한국어 라벨을 필터링할 수 있다. 가입·프로필 공통.
Future<String?> showTimezonePicker(
  BuildContext context, {
  String? selected,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _TimezonePickerDialog(selected: selected),
  );
}

class _TimezonePickerDialog extends StatefulWidget {
  const _TimezonePickerDialog({this.selected});

  final String? selected;

  @override
  State<_TimezonePickerDialog> createState() => _TimezonePickerDialogState();
}

class _TimezonePickerDialogState extends State<_TimezonePickerDialog> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<MapEntry<String, String>> get _filtered {
    final q = _query.text.trim().toLowerCase();
    final entries = kTimezones.entries;
    if (q.isEmpty) return entries.toList();
    return entries
        .where((e) =>
            e.key.toLowerCase().contains(q) ||
            e.value.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return AlertDialog(
      title: Text(context.l10n.timezonePickerTitle),
      content: SizedBox(
        width: 360,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: context.l10n.timezonePickerSearchHint,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: filtered.isEmpty
                  ? Center(child: Text(context.l10n.timezonePickerEmpty))
                  : ListView.builder(
                      itemCount: filtered.length,
                      itemBuilder: (context, i) {
                        final e = filtered[i];
                        final isSelected = e.key == widget.selected;
                        return ListTile(
                          dense: true,
                          selected: isSelected,
                          title: Text(e.value),
                          subtitle: Text(e.key),
                          trailing: isSelected
                              ? const Icon(Icons.check, size: 18)
                              : null,
                          onTap: () => Navigator.of(context).pop(e.key),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
      ],
    );
  }
}
