import 'package:flutter/material.dart';

import '../localization/bs_calendar_labels.dart';
import '../localization/launch_copy.dart';
import '../services/bs_calendar.dart';
import '../services/calendar_time.dart';
import '../services/friendly_time.dart';
import '../theme/app_theme.dart';

/// A real day. [bs] is set only when the day was chosen in the Nepali calendar.
class PickedDay {
  const PickedDay(this.ad, {this.bs});

  final DateTime ad;
  final BsDay? bs;
}

/// Opens a modal bottom-sheet date picker supporting Bikram Sambat and Gregorian
/// calendars. Returns `null` when dismissed or cancelled.
Future<PickedDay?> showFamilyDatePicker(
  BuildContext context, {
  DateTime? initial,
  required DateTime first,
  required DateTime last,
  bool? startInBs,
  bool startWithYear = false,
  String? title,
  DateTime Function()? now,
}) {
  return showModalBottomSheet<PickedDay>(
    context: context,
    isScrollControlled: true,
    backgroundColor: context.colors.sheet,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
    ),
    builder: (_) => _FamilyDatePickerSheet(
      initial: initial,
      first: first,
      last: last,
      startInBs: startInBs ?? true,
      startWithYear: startWithYear,
      title: title,
      now: now,
    ),
  );
}

/// A read-only looking field that opens the picker; used in forms.
class FamilyDateField extends StatelessWidget {
  const FamilyDateField({
    super.key,
    required this.label,
    this.value,
    this.placeholder,
    this.errorText,
    this.helperText,
    this.enabled = true,
    this.onTap,
    this.onClear,
  });

  final String label;
  final String? value;
  final String? placeholder;
  final String? errorText;
  final String? helperText;
  final bool enabled;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final hasValue = value != null && value!.isNotEmpty;
    final canTap = enabled && onTap != null;
    final canClear = enabled && hasValue && onClear != null;

    return Semantics(
      button: canTap,
      enabled: enabled,
      label: label,
      value: hasValue ? value : placeholder,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: canTap ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: InputDecorator(
              isEmpty: !hasValue && (placeholder == null || placeholder!.isEmpty),
              decoration: InputDecoration(
                labelText: label,
                errorText: errorText,
                helperText: helperText,
                enabled: enabled,
                suffixIcon: canClear
                    ? IconButton(
                        tooltip: copy(ne: 'हटाउनुहोस्', en: 'Clear'),
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: onClear,
                      )
                    : Icon(
                        Icons.calendar_today_outlined,
                        size: 20,
                        color: context.colors.muted,
                      ),
              ),
              child: Text(
                hasValue ? value! : (placeholder ?? ''),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: !enabled
                      ? context.colors.muted.withValues(alpha: 0.6)
                      : hasValue
                          ? context.colors.text
                          : context.colors.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _PickerView { days, years, months }

DateTime _dateOnly(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

DateTime _clampDate(DateTime value, DateTime first, DateTime last) {
  if (value.isBefore(first)) return first;
  if (value.isAfter(last)) return last;
  return value;
}

String _adIso(DateTime date) {
  final y = date.year.toString().padLeft(4, '0');
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '$y-$m-$d';
}

String _adMonthName(int year, int month, {required bool nepali}) {
  return friendlyDate(DateTime.utc(year, month, 1), nepali: nepali)
      .split(' ')[1];
}

class _FamilyDatePickerSheet extends StatefulWidget {
  const _FamilyDatePickerSheet({
    required this.initial,
    required this.first,
    required this.last,
    required this.startInBs,
    required this.startWithYear,
    required this.title,
    required this.now,
  });

  final DateTime? initial;
  final DateTime first;
  final DateTime last;
  final bool startInBs;
  final bool startWithYear;
  final String? title;
  final DateTime Function()? now;

  @override
  State<_FamilyDatePickerSheet> createState() => _FamilyDatePickerSheetState();
}

class _FamilyDatePickerSheetState extends State<_FamilyDatePickerSheet> {
  static const int _yearColumns = 3;
  static const double _yearRowExtent = 52;

  late final DateTime _first;
  late final DateTime _last;
  late final DateTime _today;
  late DateTime _selected;
  late bool _inBs;
  late int _displayYear;
  late int _displayMonth;
  late _PickerView _view;
  final ScrollController _yearScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _first = _dateOnly(widget.first);
    _last = _dateOnly(widget.last);
    assert(!_first.isAfter(_last), 'first date must not be after last date');

    final nepalNow = nepalWallClock((widget.now ?? DateTime.now)());
    _today = DateTime.utc(nepalNow.year, nepalNow.month, nepalNow.day);

    final candidate =
        widget.initial == null ? _today : _dateOnly(widget.initial!);
    _selected = _clampDate(candidate, _first, _last);

    final selectedBs = BsDay.fromAd(_selected);
    _inBs = widget.startInBs && selectedBs != null;
    if (widget.startInBs && selectedBs != null) {
      _displayYear = selectedBs.year;
      _displayMonth = selectedBs.month;
    } else {
      _displayYear = _selected.year;
      _displayMonth = _selected.month;
    }

    _view = widget.startWithYear ? _PickerView.years : _PickerView.days;
    if (_view == _PickerView.years) {
      _scheduleScrollToDisplayYear();
    }
  }

  @override
  void dispose() {
    _yearScroll.dispose();
    super.dispose();
  }

  bool get _canUseBs => BsDay.fromAd(_selected) != null;

  bool _bsYearInRange(int year) {
    final startAd = BsDay(year, 1, 1).ad;
    final lastMonthLen = BsDay(year, 12, 1).daysInMonth;
    if (startAd == null || lastMonthLen == null) return false;
    final endAd = BsDay(year, 12, lastMonthLen).ad;
    if (endAd == null) return false;
    return !endAd.isBefore(_first) && !startAd.isAfter(_last);
  }

  bool _bsMonthInRange(int year, int month) {
    final first = BsDay(year, month, 1);
    final startAd = first.ad;
    final len = first.daysInMonth;
    if (startAd == null || len == null) return false;
    final endAd = startAd.add(Duration(days: len - 1));
    return !endAd.isBefore(_first) && !startAd.isAfter(_last);
  }

  bool _adMonthInRange(int year, int month) {
    final startAd = DateTime.utc(year, month, 1);
    final endAd = DateTime.utc(year, month + 1, 0);
    return !endAd.isBefore(_first) && !startAd.isAfter(_last);
  }

  List<int> _visibleYears() {
    if (_inBs) {
      return BsDay.supportedYears.where(_bsYearInRange).toList().reversed.toList();
    }
    return [for (var year = _last.year; year >= _first.year; year--) year];
  }

  void _scheduleScrollToDisplayYear() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _view != _PickerView.years || !_yearScroll.hasClients) {
        return;
      }
      final years = _visibleYears();
      final index = years.indexOf(_displayYear);
      if (index < 0) return;
      final row = index ~/ _yearColumns;
      final target = (row * _yearRowExtent) - _yearRowExtent;
      final clamped = target.clamp(0.0, _yearScroll.position.maxScrollExtent);
      _yearScroll.jumpTo(clamped);
    });
  }

  BsDay? _adjacentBsMonth(int delta) {
    final current = BsDay(_displayYear, _displayMonth, 1);
    final firstAd = current.ad;
    final count = current.daysInMonth;
    if (firstAd == null || count == null) return null;
    final neighborAd = delta < 0
        ? firstAd.subtract(const Duration(days: 1))
        : firstAd.add(Duration(days: count));
    final neighbor = BsDay.fromAd(neighborAd);
    if (neighbor == null || !_bsMonthInRange(neighbor.year, neighbor.month)) {
      return null;
    }
    return BsDay(neighbor.year, neighbor.month, 1);
  }

  DateTime? _adjacentAdMonth(int delta) {
    final neighbor = DateTime.utc(_displayYear, _displayMonth + delta, 1);
    if (!_adMonthInRange(neighbor.year, neighbor.month)) return null;
    return neighbor;
  }

  void _moveMonth(int delta) {
    if (_inBs) {
      final target = _adjacentBsMonth(delta);
      if (target == null) return;
      setState(() {
        _displayYear = target.year;
        _displayMonth = target.month;
      });
    } else {
      final target = _adjacentAdMonth(delta);
      if (target == null) return;
      setState(() {
        _displayYear = target.year;
        _displayMonth = target.month;
      });
    }
  }

  void _switchCalendar(bool toBs) {
    if (toBs == _inBs) return;
    if (toBs) {
      final bs = BsDay.fromAd(_selected);
      if (bs == null) return;
      setState(() {
        _inBs = true;
        _displayYear = bs.year;
        _displayMonth = bs.month;
      });
    } else {
      setState(() {
        _inBs = false;
        _displayYear = _selected.year;
        _displayMonth = _selected.month;
      });
    }
    if (_view == _PickerView.years) {
      _scheduleScrollToDisplayYear();
    }
  }

  void _selectDay(DateTime ad) {
    if (ad.isBefore(_first) || ad.isAfter(_last)) return;
    setState(() {
      _selected = ad;
      if (_inBs) {
        final bs = BsDay.fromAd(ad);
        if (bs != null) {
          _displayYear = bs.year;
          _displayMonth = bs.month;
        }
      } else {
        _displayYear = ad.year;
        _displayMonth = ad.month;
      }
    });
  }

  void _toggleYearView() {
    setState(() {
      _view = _view == _PickerView.days ? _PickerView.years : _PickerView.days;
    });
    if (_view == _PickerView.years) {
      _scheduleScrollToDisplayYear();
    }
  }

  void _selectYear(int year) {
    setState(() {
      _displayYear = year;
      _view = _PickerView.months;
    });
  }

  void _selectMonth(int month) {
    final inRange = _inBs
        ? _bsMonthInRange(_displayYear, month)
        : _adMonthInRange(_displayYear, month);
    if (!inRange) return;
    setState(() {
      _displayMonth = month;
      _view = _PickerView.days;
    });
  }

  void _choose() {
    final bs = _inBs ? BsDay.fromAd(_selected) : null;
    Navigator.of(context).pop(PickedDay(_selected, bs: bs));
  }

  String? _otherRangeLabel(BuildContext context) {
    final nepali = context.usesNepali;
    if (_inBs) {
      final first = BsDay(_displayYear, _displayMonth, 1);
      final firstAd = first.ad;
      final count = first.daysInMonth;
      if (firstAd == null || count == null) return null;
      final lastAd = firstAd.add(Duration(days: count - 1));
      return '${friendlyDate(firstAd, nepali: nepali)} – ${friendlyDate(lastAd, nepali: nepali)}';
    }
    final firstAd = DateTime.utc(_displayYear, _displayMonth, 1);
    final lastAd = DateTime.utc(_displayYear, _displayMonth + 1, 0);
    final firstBs = BsDay.fromAd(firstAd);
    final lastBs = BsDay.fromAd(lastAd);
    if (firstBs == null && lastBs == null) return null;
    if (firstBs == null) return context.bsMonthYear(lastBs!);
    if (lastBs == null) return context.bsMonthYear(firstBs);
    if (firstBs.year == lastBs.year && firstBs.month == lastBs.month) {
      return context.bsMonthYear(firstBs);
    }
    if (firstBs.year == lastBs.year) {
      return '${context.bsMonthName(firstBs.month)} – ${context.bsMonthName(lastBs.month)} ${context.bsNumber(lastBs.year)}';
    }
    return '${context.bsMonthName(firstBs.month)} ${context.bsNumber(firstBs.year)} – ${context.bsMonthName(lastBs.month)} ${context.bsNumber(lastBs.year)}';
  }

  String _headerButtonText(BuildContext context) {
    final nepali = context.usesNepali;
    final yearText = _inBs
        ? context.bsNumber(_displayYear)
        : localDigits('$_displayYear', nepali: nepali);
    if (_view == _PickerView.months) {
      return _inBs
          ? context.launchText(ne: '$yearText वि.सं.', en: '$yearText BS')
          : context.launchText(ne: '$yearText ई.सं.', en: '$yearText AD');
    }
    if (_inBs) {
      return '${context.bsMonthName(_displayMonth)} $yearText';
    }
    return '${_adMonthName(_displayYear, _displayMonth, nepali: nepali)} $yearText';
  }

  @override
  Widget build(BuildContext context) {
    final copy = context.launchText;
    final theme = Theme.of(context);
    final canPrev =
        _inBs ? _adjacentBsMonth(-1) != null : _adjacentAdMonth(-1) != null;
    final canNext =
        _inBs ? _adjacentBsMonth(1) != null : _adjacentAdMonth(1) != null;
    final otherRange = _otherRangeLabel(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.92;

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.colors.outline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                widget.title ?? copy(ne: 'मिति छान्नुहोस्', en: 'Choose a date'),
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              _buildCalendarSwitch(context),
              const SizedBox(height: 12),
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('family-date-prev'),
                    tooltip: copy(ne: 'अघिल्लो महिना', en: 'Previous month'),
                    style: IconButton.styleFrom(
                      backgroundColor: context.colors.stone,
                      minimumSize: const Size(48, 48),
                      shape: const CircleBorder(),
                    ),
                    onPressed: _view == _PickerView.days && canPrev
                        ? () => _moveMonth(-1)
                        : null,
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Expanded(
                    child: TextButton(
                      key: const ValueKey('family-date-month'),
                      style: TextButton.styleFrom(
                        foregroundColor: context.colors.text,
                        minimumSize: const Size(48, 48),
                      ),
                      onPressed: _toggleYearView,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _headerButtonText(context),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              _view == _PickerView.days
                                  ? Icons.arrow_drop_down
                                  : Icons.arrow_drop_up,
                              color: context.colors.text,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('family-date-next'),
                    tooltip: copy(ne: 'अर्को महिना', en: 'Next month'),
                    style: IconButton.styleFrom(
                      backgroundColor: context.colors.stone,
                      minimumSize: const Size(48, 48),
                      shape: const CircleBorder(),
                    ),
                    onPressed: _view == _PickerView.days && canNext
                        ? () => _moveMonth(1)
                        : null,
                    icon: const Icon(Icons.chevron_right),
                  ),
                ],
              ),
              if (_view == _PickerView.days && otherRange != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    otherRange,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              const SizedBox(height: 4),
              switch (_view) {
                _PickerView.days => _buildDayGrid(context),
                _PickerView.years => _buildYearList(context),
                _PickerView.months => _buildMonthGrid(context),
              },
              const SizedBox(height: 12),
              _buildSelectedSummary(context),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('family-date-choose'),
                // Only a day the person can see may be chosen.
                onPressed: _view == _PickerView.days ? _choose : null,
                child: Text(
                  copy(ne: 'यो दिन छान्नुहोस्', en: 'Choose this day'),
                  textAlign: TextAlign.center,
                ),
              ),
              const SizedBox(height: 4),
              TextButton(
                key: const ValueKey('family-date-cancel'),
                style: TextButton.styleFrom(
                  foregroundColor: context.colors.muted,
                  minimumSize: const Size.fromHeight(48),
                ),
                onPressed: () => Navigator.of(context).pop(),
                child: Text(copy(ne: 'रद्द', en: 'Cancel')),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Matches `_switch` in `family_events_screen.dart`.
  Widget _buildCalendarSwitch(BuildContext context) {
    final copy = context.launchText;
    final style = Theme.of(context).textTheme.titleMedium;
    final canUseBs = _canUseBs;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(32),
      ),
      child: SegmentedButton<bool>(
        showSelectedIcon: false,
        expandedInsets: EdgeInsets.zero,
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
          side: const WidgetStatePropertyAll(BorderSide.none),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? context.colors.raised
                : context.colors.stone,
          ),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return context.colors.muted.withValues(alpha: 0.45);
            }
            return states.contains(WidgetState.selected)
                ? context.colors.text
                : context.colors.muted;
          }),
          textStyle: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? style?.copyWith(fontWeight: FontWeight.w700)
                : style?.copyWith(fontWeight: FontWeight.w500),
          ),
        ),
        segments: [
          ButtonSegment<bool>(
            value: true,
            enabled: canUseBs,
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                copy(ne: 'वि.सं.', en: 'BS'),
                key: const ValueKey('family-date-bs'),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
          ButtonSegment<bool>(
            value: false,
            label: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                copy(ne: 'ई.सं.', en: 'AD'),
                key: const ValueKey('family-date-ad'),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
        ],
        selected: {_inBs},
        onSelectionChanged: (selection) => _switchCalendar(selection.first),
      ),
    );
  }

  Widget _buildDayGrid(BuildContext context) {
    final theme = Theme.of(context);
    final DateTime firstAd;
    final int count;
    if (_inBs) {
      final firstBs = BsDay(_displayYear, _displayMonth, 1);
      final resolved = firstBs.ad;
      final days = firstBs.daysInMonth;
      if (resolved == null || days == null) {
        return const SizedBox.shrink();
      }
      firstAd = resolved;
      count = days;
    } else {
      firstAd = DateTime.utc(_displayYear, _displayMonth, 1);
      count = DateTime.utc(_displayYear, _displayMonth + 1, 0).day;
    }
    final offset = firstAd.weekday % 7;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Row(
            children: [
              for (final name in context.bsWeekdays)
                Expanded(
                  child: Center(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        name,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: context.colors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        for (var row = 0; row < offset + count; row += 7)
          Row(
            children: [
              for (var col = 0; col < 7; col++)
                Expanded(
                  child: _buildDaySlot(
                    context,
                    index: row + col - offset,
                    count: count,
                    firstAd: firstAd,
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildDaySlot(
    BuildContext context, {
    required int index,
    required int count,
    required DateTime firstAd,
  }) {
    if (index < 0 || index >= count) {
      return const SizedBox(height: 48);
    }
    final ad = firstAd.add(Duration(days: index));
    final bs = _inBs ? BsDay(_displayYear, _displayMonth, index + 1) : BsDay.fromAd(ad);
    final enabled = !ad.isBefore(_first) && !ad.isAfter(_last);
    final selected = ad == _selected;
    final isToday = ad == _today;
    final nepali = context.usesNepali;
    final copy = context.launchText;

    final primaryText = _inBs && bs != null
        ? context.bsNumber(bs.day)
        : localDigits('${ad.day}', nepali: nepali);
    final secondaryText = _inBs
        ? localDigits('${ad.day}', nepali: nepali)
        : (bs != null ? context.bsNumber(bs.day) : null);

    final adFull = MaterialLocalizations.of(context).formatFullDate(ad);
    final semanticLabel = [
      if (_inBs && bs != null) context.bsDate(bs),
      adFull,
      if (!_inBs && bs != null) context.bsDate(bs),
      if (isToday) copy(ne: 'आज', en: 'Today'),
    ].join(', ');

    final Color primaryColor;
    final Color secondaryColor;
    if (selected) {
      primaryColor = Colors.white;
      secondaryColor = Colors.white.withValues(alpha: 0.85);
    } else if (!enabled) {
      primaryColor = context.colors.muted.withValues(alpha: 0.4);
      secondaryColor = context.colors.muted.withValues(alpha: 0.35);
    } else if (isToday) {
      primaryColor = context.colors.accent;
      secondaryColor = context.colors.muted;
    } else {
      primaryColor = context.colors.text;
      secondaryColor = context.colors.muted;
    }

    final theme = Theme.of(context);
    return Semantics(
      key: ValueKey('family-date-day-${_adIso(ad)}'),
      selected: selected,
      enabled: enabled,
      button: enabled,
      label: semanticLabel,
      onTap: enabled ? () => _selectDay(ad) : null,
      child: ExcludeSemantics(
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: enabled ? () => _selectDay(ad) : null,
            child: SizedBox(
              height: 48,
              child: Center(
                child: Container(
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? AppTheme.sindoor : Colors.transparent,
                    border: !selected && isToday
                        ? Border.all(color: context.colors.accent, width: 1.5)
                        : null,
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          primaryText,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                            height: 1.1,
                            fontWeight: selected || isToday
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: primaryColor,
                          ),
                        ),
                        if (secondaryText != null)
                          Text(
                            secondaryText,
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontSize: 10,
                              height: 1.05,
                              color: secondaryColor,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildYearList(BuildContext context) {
    final years = _visibleYears();
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    return SizedBox(
      height: 260,
      child: SingleChildScrollView(
        controller: _yearScroll,
        child: Column(
          children: [
            for (var i = 0; i < years.length; i += _yearColumns)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  children: [
                    for (var col = 0; col < _yearColumns; col++) ...[
                      if (col > 0) const SizedBox(width: 6),
                      Expanded(
                        child: i + col < years.length
                            ? _yearChip(
                                context,
                                year: years[i + col],
                                label: _inBs
                                    ? context.bsNumber(years[i + col])
                                    : localDigits(
                                        '${years[i + col]}',
                                        nepali: nepali,
                                      ),
                                selected: years[i + col] == _displayYear,
                                theme: theme,
                              )
                            : const SizedBox(height: 48),
                      ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _yearChip(
    BuildContext context, {
    required int year,
    required String label,
    required bool selected,
    required ThemeData theme,
  }) {
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? AppTheme.sindoor : context.colors.stone,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          key: ValueKey('family-date-year-$year'),
          borderRadius: BorderRadius.circular(24),
          onTap: () => _selectYear(year),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: selected ? Colors.white : context.colors.text,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMonthGrid(BuildContext context) {
    final nepali = context.usesNepali;
    final theme = Theme.of(context);
    return Column(
      children: [
        for (var row = 0; row < 4; row++)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                for (var col = 0; col < 3; col++) ...[
                  if (col > 0) const SizedBox(width: 6),
                  Expanded(
                    child: _monthChip(
                      context,
                      month: row * 3 + col + 1,
                      nepali: nepali,
                      theme: theme,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _monthChip(
    BuildContext context, {
    required int month,
    required bool nepali,
    required ThemeData theme,
  }) {
    final enabled = _inBs
        ? _bsMonthInRange(_displayYear, month)
        : _adMonthInRange(_displayYear, month);
    final selected = month == _displayMonth &&
        ((_inBs && BsDay.fromAd(_selected)?.year == _displayYear) ||
            (!_inBs && _selected.year == _displayYear));
    final label = _inBs
        ? context.bsMonthName(month)
        : _adMonthName(_displayYear, month, nepali: nepali);

    return Semantics(
      selected: selected,
      enabled: enabled,
      button: enabled,
      child: Material(
        color: selected
            ? AppTheme.sindoor
            : enabled
                ? context.colors.stone
                : Colors.transparent,
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          key: ValueKey('family-date-month-$month'),
          borderRadius: BorderRadius.circular(24),
          onTap: enabled ? () => _selectMonth(month) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: selected
                          ? Colors.white
                          : enabled
                              ? context.colors.text
                              : context.colors.muted.withValues(alpha: 0.4),
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSelectedSummary(BuildContext context) {
    final theme = Theme.of(context);
    final selectedBs = BsDay.fromAd(_selected);
    final adFull = MaterialLocalizations.of(context).formatFullDate(_selected);
    final bsFull = selectedBs == null ? null : context.bsDate(selectedBs);

    final primary = _inBs && bsFull != null ? bsFull : adFull;
    final secondary = _inBs ? adFull : bsFull;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: context.colors.stone,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Text(
            primary,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              color: context.colors.text,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (secondary != null) ...[
            const SizedBox(height: 2),
            Text(
              secondary,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}
