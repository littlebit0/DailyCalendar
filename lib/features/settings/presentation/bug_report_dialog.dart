import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/localization/app_localizations.dart';
import '../../../core/support/bug_report_service.dart';
import '../../../core/theme/daily_ui.dart';

/// Rejects an edit that would make the whole report too large to send.
class _BugReportBudgetFormatter extends TextInputFormatter {
  const _BugReportBudgetFormatter(this.fits);

  final bool Function(String text) fits;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => fits(newValue.text) ? newValue : oldValue;
}

class BugReportDialog extends StatefulWidget {
  const BugReportDialog({super.key, required this.email, this.initialDraft});

  final String email;
  final BugReportDraft? initialDraft;

  @override
  State<BugReportDialog> createState() => _BugReportDialogState();
}

class _BugReportDialogState extends State<BugReportDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _reproductionController = TextEditingController();
  final _expectedController = TextEditingController();
  final _actualController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    if (draft != null) {
      _titleController.text = draft.title;
      _descriptionController.text = draft.description;
      _reproductionController.text = draft.reproductionSteps;
      _expectedController.text = draft.expectedBehavior;
      _actualController.text = draft.actualBehavior;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    _reproductionController.dispose();
    _expectedController.dispose();
    _actualController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: DailyUi.pageBackground(context),
      surfaceTintColor: Colors.transparent,
      shape: DailyUi.popupShape(context),
      insetPadding: EdgeInsets.symmetric(
        horizontal: DailyUi.isDesktop ? 40 : 14,
        vertical: DailyUi.isDesktop ? 32 : 18,
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
      title: Row(
        children: [
          const DailySettingsIcon(
            icon: Icons.bug_report_outlined,
            color: DailyUi.warning,
          ),
          const SizedBox(width: 10),
          Text(
            context.tr('버그 제보'),
            style: const TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w800,
              letterSpacing: 0,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DailyInfoCallout(
                  icon: Icons.lock_outline_rounded,
                  title: context.tr('연락처 보호'),
                  text: context.tr(
                    'Google 계정 이메일 {email}을 제보 연락처로 수집해요. 이메일은 제보와 함께 Daily 서버에 비공개로 저장되고 90일 뒤 삭제돼요.',
                    args: {'email': widget.email},
                  ),
                ),
                const SizedBox(height: 8),
                DailyInfoCallout(
                  icon: Icons.public_outlined,
                  color: DailyUi.warning,
                  text: context.tr(
                    '작성한 제보 내용은 공개되지 않고 Daily 서버에 비공개로 저장돼요. 로그인 정보·이메일·전화번호와 따옴표 안의 글은 저장 전에 가려져요.',
                  ),
                ),
                const SizedBox(height: 16),
                _field(
                  key: const ValueKey('bug-report-title'),
                  controller: _titleController,
                  label: context.tr('제목'),
                  icon: Icons.title_rounded,
                  maxLength: 120,
                  autofocus: true,
                ),
                const SizedBox(height: 10),
                _field(
                  key: const ValueKey('bug-report-description'),
                  controller: _descriptionController,
                  label: context.tr('문제 설명'),
                  icon: Icons.description_outlined,
                  maxLength: 4000,
                  minLines: 3,
                  maxLines: 6,
                ),
                const SizedBox(height: 10),
                _field(
                  key: const ValueKey('bug-report-reproduction'),
                  controller: _reproductionController,
                  label: context.tr('재현 방법'),
                  icon: Icons.format_list_numbered_rounded,
                  maxLength: 4000,
                  minLines: 3,
                  maxLines: 6,
                ),
                const SizedBox(height: 10),
                _field(
                  key: const ValueKey('bug-report-expected'),
                  controller: _expectedController,
                  label: context.tr('예상 동작'),
                  icon: Icons.check_circle_outline_rounded,
                  maxLength: 2000,
                  minLines: 2,
                  maxLines: 4,
                ),
                const SizedBox(height: 10),
                _field(
                  key: const ValueKey('bug-report-actual'),
                  controller: _actualController,
                  label: context.tr('실제 동작'),
                  icon: Icons.error_outline_rounded,
                  maxLength: 2000,
                  minLines: 2,
                  maxLines: 4,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(88, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(context.tr('취소')),
        ),
        FilledButton.icon(
          key: const ValueKey('submit-bug-report'),
          onPressed: _submit,
          icon: const Icon(Icons.send_outlined),
          label: Text(context.tr('제보 보내기')),
          style: FilledButton.styleFrom(
            backgroundColor: DailyUi.accent(context),
            foregroundColor: DailyUi.onAccent(context),
            minimumSize: const Size(150, 44),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ],
    );
  }

  BugReportDraft _draftWith(TextEditingController changed, String text) {
    String value(TextEditingController controller) =>
        identical(controller, changed) ? text : controller.text;
    return BugReportDraft(
      title: value(_titleController),
      description: value(_descriptionController),
      reproductionSteps: value(_reproductionController),
      expectedBehavior: value(_expectedController),
      actualBehavior: value(_actualController),
    );
  }

  bool Function(String) _fitsWith(TextEditingController controller) =>
      (text) => bugReportDraftFits(_draftWith(controller, text));

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required int maxLength,
    int minLines = 1,
    int maxLines = 1,
    bool autofocus = false,
  }) {
    return TextFormField(
      key: key,
      controller: controller,
      autofocus: autofocus,
      minLines: minLines,
      maxLines: maxLines,
      maxLength: maxLength,
      // The character limit alone cannot bound the request: a single emoji
      // sequence is one character but dozens of bytes.
      inputFormatters: [_BugReportBudgetFormatter(_fitsWith(controller))],
      textInputAction: maxLines == 1
          ? TextInputAction.next
          : TextInputAction.newline,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon),
        fillColor: DailyUi.groupedSurface(context),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: DailyUi.separator(context)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: DailyUi.separator(context)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: DailyUi.accent(context), width: 1.5),
        ),
      ),
      validator: (value) => value == null || value.trim().isEmpty
          ? context.tr('필수 입력 항목이에요.')
          : null,
    );
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(
      BugReportDraft(
        title: _titleController.text,
        description: _descriptionController.text,
        reproductionSteps: _reproductionController.text,
        expectedBehavior: _expectedController.text,
        actualBehavior: _actualController.text,
      ),
    );
  }
}
