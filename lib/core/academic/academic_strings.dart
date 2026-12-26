import 'package:flutter/widgets.dart';

enum AcademicText {
  title,
  school,
  categoryColor,
  year,
  preview,
  importSelected,
  refresh,
  automatic,
  source,
  unavailable,
  notSupported,
  lastUpdated,
  never,
  selection,
  selectionNote,
  selectAll,
  disconnect,
  reconnect,
  remove,
  removeConfirm,
  removed,
  cancel,
  result,
  preserved,
  failed,
  supplementMissing,
  connected,
  show,
  yearRange,
}

String academicText(
  BuildContext context,
  AcademicText key, [
  Map<String, Object> args = const {},
]) {
  final index = switch (Localizations.localeOf(context).languageCode) {
    'ko' => 0,
    'ja' => 2,
    'zh' => 3,
    _ => 1,
  };
  var value = _strings[key]![index];
  for (final entry in args.entries) {
    value = value.replaceAll('{${entry.key}}', '${entry.value}');
  }
  return value;
}

const _strings = <AcademicText, List<String>>{
  AcademicText.title: ['대학교 학사일정', 'University calendar', '大学の学年暦', '大學行事曆'],
  AcademicText.school: ['대학교', 'University', '大学', '大學'],
  AcademicText.categoryColor: ['분류 색상', 'Category color', '分類の色', '分類顏色'],
  AcademicText.year: ['연도', 'Year', '年', '年份'],
  AcademicText.preview: ['학사일정 확인', 'Preview calendar', '学年暦を確認', '預覽行事曆'],
  AcademicText.importSelected: [
    '선택한 일정 가져오기',
    'Import selected events',
    '選択した予定を取り込む',
    '匯入所選行程',
  ],
  AcademicText.refresh: ['지금 업데이트', 'Update now', '今すぐ更新', '立即更新'],
  AcademicText.automatic: [
    '앱을 열거나 돌아오면 하루 한 번 자동으로 확인해요',
    'Checks automatically once a day when you open the app',
    'アプリを開くと、1日1回自動で確認します',
    '開啟或回到 App 時，每天自動檢查一次',
  ],
  AcademicText.source: ['공식 학사일정', 'Official calendar', '公式学年暦', '官方行事曆'],
  AcademicText.unavailable: [
    '학사일정을 불러오거나 저장하지 못했어요. 기존 일정은 그대로예요.',
    'Could not load or save the calendar. Existing events are kept.',
    '学年暦の取得または保存に失敗しました。既存の予定は保持されます。',
    '無法載入或儲存行事曆，既有行程會保留。',
  ],
  AcademicText.notSupported: [
    '이 대학의 학사일정 연동은 준비 중이에요. 저장된 연결은 아래에서 관리할 수 있어요.',
    'Calendar integration for this university is not available yet. Saved connections can be managed below.',
    'この大学の学年暦連携は準備中です。保存済みの連携は下で管理できます。',
    '此大學的行事曆整合尚在準備中。已儲存的連結可在下方管理。',
  ],
  AcademicText.lastUpdated: [
    '마지막 업데이트: {date}',
    'Last updated: {date}',
    '最終更新: {date}',
    '最後更新：{date}',
  ],
  AcademicText.never: [
    '아직 업데이트하지 않았어요',
    'Not updated yet',
    'まだ更新されていません',
    '尚未更新',
  ],
  AcademicText.selection: [
    '가져올 일정 ({count})',
    'Events to import ({count})',
    '取り込む予定 ({count})',
    '要匯入的行程（{count}）',
  ],
  AcademicText.selectionNote: [
    '선택하지 않은 기존 일정은 그대로 두고, 자동 갱신에서는 빼요.',
    'Existing unselected events are kept and excluded from automatic updates.',
    '選択しない既存の予定は保持し、自動更新から除外します。',
    '未選取的既有行程會保留，但不再自動更新。',
  ],
  AcademicText.selectAll: ['전체 선택', 'Select all', 'すべて選択', '全選'],
  AcademicText.disconnect: [
    '연동 해제 · 일정 유지',
    'Disconnect and keep events',
    '連携解除・予定を保持',
    '解除連結並保留行程',
  ],
  AcademicText.reconnect: [
    '자동 갱신 다시 연결',
    'Reconnect automatic updates',
    '自動更新を再接続',
    '重新連結自動更新',
  ],
  AcademicText.remove: [
    '가져온 일정 제거',
    'Remove imported events',
    '取り込んだ予定を削除',
    '移除匯入的行程',
  ],
  AcademicText.removeConfirm: [
    '이 대학에서 가져온 일정만 지우고 연동을 해제해요. 개인 일정과 분류는 그대로 둬요. 지운 내용은 연결된 기기에도 반영되고, 다시 가져오거나 연결해도 돌아오지 않아요.',
    'Delete only events imported from this university and disconnect. Personal events and categories are kept. Deletions sync to linked devices. Removed events will not come back, even if you import again or reconnect.',
    'この大学から取り込んだ予定のみ削除し、連携を解除します。個人の予定と分類は保持します。削除は連携端末にも同期されます。削除した予定は、再度取り込んだり再接続したりしても戻りません。',
    '僅刪除此大學匯入的行程並解除連結。保留個人行程與分類，刪除會同步至已連結的裝置。已移除的行程即使重新匯入或重新連結也不會恢復。',
  ],
  AcademicText.removed: [
    '가져온 일정을 지웠어요. 다시 가져오거나 다시 연결해도 돌아오지 않아요.',
    'Imported events removed. They will not come back, even if you import again or reconnect.',
    '取り込んだ予定を削除しました。再度取り込んだり再接続したりしても戻りません。',
    '已移除匯入的行程。即使重新匯入或重新連結也不會恢復。',
  ],
  AcademicText.cancel: ['취소', 'Cancel', 'キャンセル', '取消'],
  AcademicText.result: [
    '추가 {added} · 갱신 {updated}',
    'Added {added} · Updated {updated}',
    '追加 {added}・更新 {updated}',
    '新增 {added}・更新 {updated}',
  ],
  AcademicText.preserved: [
    '직접 바꾸거나 지운 일정 {count}개는 유지',
    '{count} events you changed or deleted are kept',
    'ご自身で変更・削除した予定{count}件は保持されます',
    '你自行修改或刪除的 {count} 個行程會保留',
  ],
  AcademicText.supplementMissing: [
    '따로 공지되는 일부 일정(계절학기 등)을 읽지 못했어요. 이미 가져온 일정은 그대로예요. 나중에 다시 업데이트해 주세요.',
    'Some separately announced dates, such as seasonal terms, could not be read. Events you already imported are unchanged. Please update again later.',
    '別途告知される一部の予定（季節学期など）を読み込めませんでした。取り込み済みの予定はそのままです。後でもう一度更新してください。',
    '部分另行公告的行程（例如季節學期）無法讀取。已匯入的行程保持不變，請稍後再更新。',
  ],
  AcademicText.failed: [
    '저장하지 못한 일정 {count}개가 있어요. 다시 업데이트해 주세요.',
    '{count} events could not be saved. Please update again.',
    '保存できなかった予定が{count}件あります。もう一度更新してください。',
    '有 {count} 個行程無法儲存，請再更新一次。',
  ],
  AcademicText.connected: [
    '연동된 학사일정',
    'Linked calendars',
    '連携中の学年暦',
    '已連結的行事曆',
  ],
  AcademicText.show: ['캘린더에 표시', 'Show in calendar', 'カレンダーに表示', '在日曆中顯示'],
  AcademicText.yearRange: [
    '{year}년 1월–12월 · 공식 제목과 캠퍼스 구분을 그대로 써요',
    'January–December {year} · Official titles and campus labels are kept',
    '{year}年1月～12月・公式の名称とキャンパス表記を保持',
    '{year}年1月至12月・保留官方標題與校區標示',
  ],
};
