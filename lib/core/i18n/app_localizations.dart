import 'package:material_ui/material_ui.dart';

class AppLocalizations {
  final String localeCode;

  const AppLocalizations(this.localeCode);

  bool get isRtl => localeCode == 'ar' || localeCode == 'he';
  TextDirection get textDirection =>
      isRtl ? TextDirection.rtl : TextDirection.ltr;

  static const Map<String, Map<String, String>> _strings = {
    'it': {
      'app_title': 'WhySignage Player',
      'subtitle': 'Zero-Config Store-First Digital Signage',
      'server_id': 'Server ID (es. srv-k7x9-m2p4-9a8b)',
      'connect': 'Connetti e Genera Codice',
      'quarantine_title': 'QUARANTENA ZERO-TRUST (PENDING_APPROVAL)',
      'quarantine_hint':
          'Inserisci questo codice nella Dashboard per approvare lo schermo:',
      'check_status': 'Verifica Stato Approvazione',
      'waiting_content':
          'In attesa di contenuti pubblicati • Modalità Offline-First attiva',
      'revoked':
          'Dispositivo revocato dall\'amministratore. Esegui un nuovo abbinamento.',
    },
    'en': {
      'app_title': 'WhySignage Player',
      'subtitle': 'Zero-Config Store-First Digital Signage',
      'server_id': 'Server ID (e.g. srv-k7x9-m2p4-9a8b)',
      'connect': 'Connect & Generate Code',
      'quarantine_title': 'ZERO-TRUST QUARANTINE (PENDING_APPROVAL)',
      'quarantine_hint':
          'Enter this confirmation code in the Dashboard to approve this display:',
      'check_status': 'Check Approval Status',
      'waiting_content':
          'Waiting for published content • Offline-First mode active',
      'revoked': 'Device revoked by administrator. Please pair again.',
    },
    'ar': {
      'app_title': 'مشغل WhySignage',
      'subtitle': 'لافتات رقمية متعددة المناطق بدون إعدادات معقدة',
      'server_id': 'معرف الخادم (srv-xxxx-xxxx-xxxx)',
      'connect': 'اتصال وإنشاء الرمز',
      'quarantine_title': 'حجر الثقة الصفرية (بانتظار الموافقة)',
      'quarantine_hint': 'أدخل رمز التأكيد هذا في لوحة التحكم للموافقة على الشاشة:',
      'check_status': 'التحقق من حالة الموافقة',
      'waiting_content': 'في انتظار نشر المحتوى • وضع عدم الاتصال نشط',
      'revoked': 'تم إلغاء ترخيص الجهاز من قبل المسؤول.',
    },
    'he': {
      'app_title': 'נגן WhySignage',
      'subtitle': 'שילוט דיגיטלי מרובה אזורים ללא תצורה מורכבת',
      'server_id': 'מזהה שרת (לדוגמה srv-k7x9-m2p4-9a8b)',
      'connect': 'התחבר וצור קוד',
      'quarantine_title': 'הסגר Zero-Trust (ממתין לאישור)',
      'quarantine_hint': 'הזן קוד אימות זה בלוח הבקרה כדי לאשר את המסך:',
      'check_status': 'בדוק סטטוס אישור',
      'waiting_content': 'ממתין לתוכן מפורסם • מצב לא מקוון פעיל',
      'revoked': 'המכשיר בוטל על ידי מנהל המערכת. אנא בצע צימוד מחדש.',
    },
  };

  String tr(String key) =>
      _strings[localeCode]?[key] ?? _strings['en']?[key] ?? key;
}
