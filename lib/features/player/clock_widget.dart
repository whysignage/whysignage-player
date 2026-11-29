import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/models/manifest.dart';
import '../../core/sync/ntp_clock.dart';

/// Resolves wall-clock DateTime in [timezone] starting from the NTP-synchronized [utcMs].
DateTime resolveClockTimeForTimezone(int utcMs, String timezone) {
  final utc = DateTime.fromMillisecondsSinceEpoch(utcMs, isUtc: true);
  final tz = timezone.trim();
  if (tz.isEmpty || tz == 'local') {
    return utc.toLocal();
  }
  if (tz.toUpperCase() == 'UTC') {
    return utc;
  }

  bool isEuDst(DateTime dtUtc) {
    final year = dtUtc.year;
    final marLastDay = DateTime.utc(year, 3, 31);
    final marLastSun =
        marLastDay.subtract(Duration(days: marLastDay.weekday % 7));
    final dstStart = DateTime.utc(year, 3, marLastSun.day, 1);

    final octLastDay = DateTime.utc(year, 10, 31);
    final octLastSun =
        octLastDay.subtract(Duration(days: octLastDay.weekday % 7));
    final dstEnd = DateTime.utc(year, 10, octLastSun.day, 1);
    return !dtUtc.isBefore(dstStart) && dtUtc.isBefore(dstEnd);
  }

  bool isUsDst(DateTime dtUtc) {
    final year = dtUtc.year;
    final mar1 = DateTime.utc(year, 3, 1);
    final firstSunMar = mar1.add(Duration(days: (7 - mar1.weekday % 7) % 7));
    final secondSunMar = firstSunMar.add(const Duration(days: 7));
    final dstStart = DateTime.utc(year, 3, secondSunMar.day, 7);

    final nov1 = DateTime.utc(year, 11, 1);
    final firstSunNov = nov1.add(Duration(days: (7 - nov1.weekday % 7) % 7));
    final dstEnd = DateTime.utc(year, 11, firstSunNov.day, 6);
    return !dtUtc.isBefore(dstStart) && dtUtc.isBefore(dstEnd);
  }

  int offsetMinutes = 0;
  final fixedUtcMatch =
      RegExp(r'^(?:UTC|GMT)([+-]\d{1,2})(?::?(\d{2}))?$', caseSensitive: false)
          .firstMatch(tz);
  if (fixedUtcMatch != null) {
    final h = int.tryParse(fixedUtcMatch.group(1)!) ?? 0;
    final m = int.tryParse(fixedUtcMatch.group(2) ?? '0') ?? 0;
    offsetMinutes = h * 60 + (h < 0 ? -m : m);
  } else {
    final etcMatch = RegExp(r'^Etc/GMT([+-]\d{1,2})$', caseSensitive: false).firstMatch(tz);
    if (etcMatch != null) {
      // POSIX Etc/GMT sign is inverted vs ISO-8601 (Etc/GMT-2 == UTC+2).
      offsetMinutes = -(int.tryParse(etcMatch.group(1)!) ?? 0) * 60;
    } else {
      switch (tz) {
        case 'Europe/Rome':
        case 'Europe/Paris':
        case 'Europe/Berlin':
        case 'Europe/Madrid':
        case 'Europe/Amsterdam':
        case 'Europe/Zurich':
        case 'Europe/Vienna':
          offsetMinutes = (isEuDst(utc) ? 2 : 1) * 60;
          break;
        case 'Europe/Athens':
        case 'Europe/Helsinki':
        case 'Asia/Jerusalem':
          offsetMinutes = (isEuDst(utc) ? 3 : 2) * 60;
          break;
        case 'Europe/London':
        case 'Europe/Dublin':
        case 'Europe/Lisbon':
          offsetMinutes = (isEuDst(utc) ? 1 : 0) * 60;
          break;
        case 'Europe/Istanbul':
        case 'Europe/Moscow':
        case 'Asia/Riyadh':
          offsetMinutes = 180;
          break;
        case 'Asia/Dubai':
          offsetMinutes = 240;
          break;
        case 'Asia/Kolkata':
          offsetMinutes = 330;
          break;
        case 'Asia/Singapore':
        case 'Asia/Shanghai':
        case 'Asia/Hong_Kong':
        case 'Australia/Perth':
          offsetMinutes = 480;
          break;
        case 'Asia/Tokyo':
        case 'Asia/Seoul':
          offsetMinutes = 540;
          break;
        case 'Australia/Sydney':
        case 'Australia/Melbourne':
          offsetMinutes = 600;
          break;
        case 'America/New_York':
        case 'America/Toronto':
          offsetMinutes = (isUsDst(utc) ? -4 : -5) * 60;
          break;
        case 'America/Chicago':
          offsetMinutes = (isUsDst(utc) ? -5 : -6) * 60;
          break;
        case 'America/Denver':
          offsetMinutes = (isUsDst(utc) ? -6 : -7) * 60;
          break;
        case 'America/Los_Angeles':
        case 'America/Vancouver':
          offsetMinutes = (isUsDst(utc) ? -7 : -8) * 60;
          break;
        case 'America/Sao_Paulo':
        case 'America/Argentina/Buenos_Aires':
          offsetMinutes = -180;
          break;
        default:
          return utc.toLocal();
      }
    }
  }
  final shifted = utc.add(Duration(minutes: offsetMinutes));
  return DateTime.utc(
    shifted.year,
    shifted.month,
    shifted.day,
    shifted.hour,
    shifted.minute,
    shifted.second,
    shifted.millisecond,
  );
}

Color _parseHexColor(String hexRaw, Color fallback) {
  var clean = hexRaw.trim().replaceFirst('#', '');
  if (clean.length == 3) {
    clean = clean.split('').map((c) => '$c$c').join();
  }
  if (clean.length == 6) {
    clean = 'FF$clean';
  }
  final val = int.tryParse(clean, radix: 16);
  return val == null ? fallback : Color(val);
}

const _weekdaysByLocale = <String, List<String>>{
  'it': ['Lunedì', 'Martedì', 'Mercoledì', 'Giovedì', 'Venerdì', 'Sabato', 'Domenica'],
  'en': ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'],
  'es': ['Lunes', 'Martes', 'Miércoles', 'Jueves', 'Viernes', 'Sábado', 'Domingo'],
  'fr': ['Lundi', 'Mardi', 'Mercredi', 'Jeudi', 'Vendredi', 'Samedi', 'Dimanche'],
  'de': ['Montag', 'Dienstag', 'Mittwoch', 'Donnerstag', 'Freitag', 'Samstag', 'Sonntag'],
  'pt-pt': ['Segunda-feira', 'Terça-feira', 'Quarta-feira', 'Quinta-feira', 'Sexta-feira', 'Sábado', 'Domingo'],
  'pt-br': ['Segunda-feira', 'Terça-feira', 'Quarta-feira', 'Quinta-feira', 'Sexta-feira', 'Sábado', 'Domingo'],
  'pl': ['Poniedziałek', 'Wtorek', 'Środa', 'Czwartek', 'Piątek', 'Sobota', 'Niedziela'],
  'ru': ['Понедельник', 'Вторник', 'Среда', 'Четверг', 'Пятница', 'Суббота', 'Воскресенье'],
  'zh': ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'],
  'hi': ['सोमवार', 'मंगलवार', 'बुधवार', 'गुरुवार', 'शुक्रवार', 'शनिवार', 'रविवार'],
  'ja': ['月曜日', '火曜日', '水曜日', '木曜日', '金曜日', '土曜日', '日曜日'],
  'ar': ['الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة', 'السبت', 'الأحد'],
  'he': ['שני', 'שלישי', 'רביעי', 'חמישי', 'שישי', 'שבת', 'ראשון'],
};

const _monthsByLocale = <String, List<String>>{
  'it': [
    'Gennaio', 'Febbraio', 'Marzo', 'Aprile', 'Maggio', 'Giugno',
    'Luglio', 'Agosto', 'Settembre', 'Ottobre', 'Novembre', 'Dicembre',
  ],
  'en': [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ],
  'es': [
    'Enero', 'Febrero', 'Marzo', 'Abril', 'Mayo', 'Junio',
    'Julio', 'Agosto', 'Septiembre', 'Octubre', 'Noviembre', 'Diciembre',
  ],
  'fr': [
    'Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
    'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre',
  ],
  'de': [
    'Januar', 'Februar', 'März', 'April', 'Mai', 'Juni',
    'Juli', 'August', 'September', 'Oktober', 'November', 'Dezember',
  ],
  'pt-pt': [
    'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
    'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro',
  ],
  'pt-br': [
    'Janeiro', 'Fevereiro', 'Março', 'Abril', 'Maio', 'Junho',
    'Julho', 'Agosto', 'Setembro', 'Outubro', 'Novembro', 'Dezembro',
  ],
  'pl': [
    'Styczeń', 'Luty', 'Marzec', 'Kwiecień', 'Maj', 'Czerwiec',
    'Lipiec', 'Sierpień', 'Wrzesień', 'Październik', 'Listopad', 'Grudzień',
  ],
  'ru': [
    'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
    'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь',
  ],
  'zh': [
    '一月', '二月', '三月', '四月', '五月', '六月',
    '七月', '八月', '九月', '十月', '十一月', '十二月',
  ],
  'hi': [
    'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून',
    'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर',
  ],
  'ja': [
    '1月', '2月', '3月', '4月', '5月', '6月',
    '7月', '8月', '9月', '10月', '11月', '12月',
  ],
  'ar': [
    'يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو',
    'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر',
  ],
  'he': [
    'ינואר', 'פברואר', 'מרץ', 'אפריל', 'מאי', 'יוני',
    'יולי', 'אוגוסט', 'ספטמבר', 'אוקטובר', 'נובמבר', 'דצמבר',
  ],
};

/// Native NTP-synchronized analog, digital, or hybrid Clock widget.
class ClockWidget extends StatefulWidget {
  final ClockConfigSpec config;
  final NtpClock clock;
  final String locale;

  const ClockWidget({
    super.key,
    required this.config,
    required this.clock,
    this.locale = 'it',
  });

  @override
  State<ClockWidget> createState() => _ClockWidgetState();
}

class _ClockWidgetState extends State<ClockWidget> {
  Timer? _timer;
  late DateTime _now;

  @override
  void initState() {
    super.initState();
    _now = resolveClockTimeForTimezone(
      widget.clock.nowUtcMs(),
      widget.config.timezone,
    );
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      final next = resolveClockTimeForTimezone(
        widget.clock.nowUtcMs(),
        widget.config.timezone,
      );
      if (next.second != _now.second || next.minute != _now.minute) {
        setState(() => _now = next);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ClockWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.timezone != widget.config.timezone) {
      _now = resolveClockTimeForTimezone(
        widget.clock.nowUtcMs(),
        widget.config.timezone,
      );
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatDigital() {
    String two(int v) => v.toString().padLeft(2, '0');
    final sec = widget.config.showSeconds ? ':${two(_now.second)}' : '';
    if (widget.config.format24h) {
      return '${two(_now.hour)}:${two(_now.minute)}$sec';
    }
    final suffix = _now.hour >= 12 ? 'PM' : 'AM';
    final h12 = _now.hour % 12 == 0 ? 12 : _now.hour % 12;
    return '${two(h12)}:${two(_now.minute)}$sec $suffix';
  }

  String _formatDate() {
    String two(int v) => v.toString().padLeft(2, '0');
    final rawLoc = widget.locale.trim().replaceAll('_', '-').toLowerCase();
    final loc = rawLoc == 'pt' ? 'pt-pt' : rawLoc;
    final weekdays = _weekdaysByLocale[loc] ?? _weekdaysByLocale['it']!;
    final months = _monthsByLocale[loc] ?? _monthsByLocale['it']!;
    switch (widget.config.dateFormat) {
      case 'short':
        return '${two(_now.day)}/${two(_now.month)}/${_now.year}';
      case 'long':
        return '${_now.day} ${months[_now.month - 1]} ${_now.year}';
      case 'weekday_date':
      default:
        return '${weekdays[_now.weekday - 1]}, ${_now.day} ${months[_now.month - 1]}';
    }
  }

  @override
  Widget build(BuildContext context) {
    final bgColor =
        _parseHexColor(widget.config.bgColor, const Color(0xFF0F172A));
    final textColor =
        _parseHexColor(widget.config.textColor, const Color(0xFFF8FAFC));
    final accentColor =
        _parseHexColor(widget.config.accentColor, const Color(0xFF38BDF8));
    final mode = widget.config.mode;
    final showAnalog = mode == 'analog' || mode == 'hybrid';
    final showDigital = mode == 'digital' || mode == 'hybrid';
    final isNeon = widget.config.style == 'neon';

    return Container(
      color: bgColor,
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final shortEdge = math.min(constraints.maxWidth, constraints.maxHeight);
          final dialSize = (mode == 'hybrid' ? shortEdge * 0.52 : shortEdge * 0.68)
              .clamp(48.0, 280.0);
          final fontSize = (shortEdge * (mode == 'hybrid' ? 0.13 : 0.22))
              .clamp(14.0, 64.0);

          return Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.config.title.trim().isNotEmpty) ...[
                    Text(
                      widget.config.title.trim(),
                      style: TextStyle(
                        color: accentColor,
                        fontSize: (fontSize * 0.45).clamp(11.0, 22.0),
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.6,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (mode == 'hybrid' &&
                      constraints.maxWidth > constraints.maxHeight * 1.3)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: dialSize,
                          height: dialSize,
                          child: CustomPaint(
                            painter: _AnalogClockPainter(
                              now: _now,
                              style: widget.config.style,
                              showSeconds: widget.config.showSeconds,
                              textColor: textColor,
                              accentColor: accentColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Text(
                          _formatDigital(),
                          style: TextStyle(
                            color: isNeon ? accentColor : textColor,
                            fontSize: fontSize,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    )
                  else ...[
                    if (showAnalog)
                      SizedBox(
                        width: dialSize,
                        height: dialSize,
                        child: CustomPaint(
                          painter: _AnalogClockPainter(
                            now: _now,
                            style: widget.config.style,
                            showSeconds: widget.config.showSeconds,
                            textColor: textColor,
                            accentColor: accentColor,
                          ),
                        ),
                      ),
                    if (showAnalog && showDigital) const SizedBox(height: 8),
                    if (showDigital)
                      Text(
                        _formatDigital(),
                        style: TextStyle(
                          color: isNeon ? accentColor : textColor,
                          fontSize: fontSize,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                  if (widget.config.showDate) ...[
                    const SizedBox(height: 6),
                    Text(
                      _formatDate(),
                      style: TextStyle(
                        color: textColor.withValues(alpha: 0.8),
                        fontSize: (fontSize * 0.42).clamp(10.0, 20.0),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AnalogClockPainter extends CustomPainter {
  final DateTime now;
  final String style;
  final bool showSeconds;
  final Color textColor;
  final Color accentColor;

  _AnalogClockPainter({
    required this.now,
    required this.style,
    required this.showSeconds,
    required this.textColor,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 * 0.92;
    final isMinimal = style == 'minimal';
    final isNeon = style == 'neon';

    final fillPaint = Paint()
      ..color = isNeon ? const Color(0xFF020617) : textColor.withValues(alpha: 0.05)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, fillPaint);

    final ringPaint = Paint()
      ..color = isNeon ? accentColor : textColor.withValues(alpha: isMinimal ? 0.5 : 0.85)
      ..style = PaintingStyle.stroke
      ..strokeWidth = isMinimal ? 1.8 : 2.8;
    canvas.drawCircle(center, radius, ringPaint);

    for (var i = 0; i < 12; i++) {
      final major = i % 3 == 0;
      if (isMinimal && !major) continue;
      final angle = (i * 30 - 90) * math.pi / 180.0;
      final outer = radius * 0.9;
      final inner = radius * (major ? 0.75 : 0.82);
      final tickPaint = Paint()
        ..color = major ? accentColor : textColor.withValues(alpha: 0.65)
        ..strokeWidth = major ? 2.4 : 1.2
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(
        Offset(center.dx + math.cos(angle) * inner,
            center.dy + math.sin(angle) * inner),
        Offset(center.dx + math.cos(angle) * outer,
            center.dy + math.sin(angle) * outer),
        tickPaint,
      );
    }

    final hourAngle =
        ((now.hour % 12) * 30 + now.minute * 0.5 - 90) * math.pi / 180.0;
    final minuteAngle =
        (now.minute * 6 + now.second * 0.1 - 90) * math.pi / 180.0;
    final secondAngle = (now.second * 6 - 90) * math.pi / 180.0;

    canvas.drawLine(
      center,
      Offset(center.dx + math.cos(hourAngle) * radius * 0.52,
          center.dy + math.sin(hourAngle) * radius * 0.52),
      Paint()
        ..color = textColor
        ..strokeWidth = math.max(2.6, radius * 0.065)
        ..strokeCap = StrokeCap.round,
    );

    canvas.drawLine(
      center,
      Offset(center.dx + math.cos(minuteAngle) * radius * 0.74,
          center.dy + math.sin(minuteAngle) * radius * 0.74),
      Paint()
        ..color = textColor
        ..strokeWidth = math.max(1.8, radius * 0.042)
        ..strokeCap = StrokeCap.round,
    );

    if (showSeconds) {
      canvas.drawLine(
        Offset(center.dx - math.cos(secondAngle) * radius * 0.14,
            center.dy - math.sin(secondAngle) * radius * 0.14),
        Offset(center.dx + math.cos(secondAngle) * radius * 0.82,
            center.dy + math.sin(secondAngle) * radius * 0.82),
        Paint()
          ..color = accentColor
          ..strokeWidth = math.max(1.2, radius * 0.025)
          ..strokeCap = StrokeCap.round,
      );
    }

    canvas.drawCircle(center, math.max(3.0, radius * 0.06), Paint()..color = accentColor);
  }

  @override
  bool shouldRepaint(covariant _AnalogClockPainter oldDelegate) =>
      oldDelegate.now.second != now.second ||
      oldDelegate.now.minute != now.minute ||
      oldDelegate.style != style ||
      oldDelegate.showSeconds != showSeconds ||
      oldDelegate.accentColor != accentColor;
}
