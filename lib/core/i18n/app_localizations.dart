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
      'poc_button': 'PoC Multizona',
      'server_id_required_label':
          'Server ID * (obbligatorio senza QR, es. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Senza URL diretto, il player cerca automaticamente il server sulla rete locale tramite questo Server ID.',
      'enrollment_token_label': 'Enrollment Token QR (Opzionale)',
      'qr_link_label': 'Link QR Onboarding (whysignage://pair?...)',
      'hide_advanced': 'Nascondi URL diretto / Relay',
      'show_advanced': 'Configurazione avanzata (LAN URL / Self-Hosted Relay)',
      'direct_server_url_label':
          'URL Diretto Server (es. http://192.168.1.50:8080)',
      'relay_url_label': 'URL Nodo Relay',
      'open_window_footer':
          'Prima di abbinare, apri la finestra nella Dashboard (Dispositivi → Apri 15 min).',
      'cancel_retry_pairing': 'Annulla / Riprova abbinamento',
      'lan_detected_prefix': 'Indirizzo LAN rilevato:',
      'window_retry_hint':
          'Se lo schermo non compare nella Dashboard, verifica che la finestra di abbinamento (Dispositivi → Apri 15 min) sia aperta e premi Annulla / Riprova.',
      'err_invalid_qr':
          'Link QR Onboarding non valido (atteso whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Inserisci il Server ID (obbligatorio quando non usi un QR code, es. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'URL Diretto Server non valido: usa il formato http://... o https://...',
      'err_invalid_relay_url':
          'URL Nodo Relay non valido: usa il formato http://... o https://...',
      'kiosk_unlock_title': 'Sblocco Modalità Kiosk',
      'kiosk_unlock_subtitle':
          'Inserisci la password amministratore per disattivare la modalità Kiosk su questo display.',
      'kiosk_password_hint': 'Password Kiosk',
      'kiosk_invalid_password': 'Password non valida',
      'cancel': 'Annulla',
      'unlock': 'Sblocca',
      'sas_fingerprint_label': 'Fingerprint SAS:',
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
      'poc_button': 'Multizone PoC',
      'server_id_required_label':
          'Server ID * (required without QR, e.g. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Without a direct URL, the player automatically discovers the server on the LAN using this Server ID.',
      'enrollment_token_label': 'Enrollment Token QR (Optional)',
      'qr_link_label': 'Onboarding QR Link (whysignage://pair?...)',
      'hide_advanced': 'Hide direct URL / Relay',
      'show_advanced': 'Advanced setup (LAN URL / Self-Hosted Relay)',
      'direct_server_url_label':
          'Direct Server URL (e.g. http://192.168.1.50:8080)',
      'relay_url_label': 'Relay Node URL',
      'open_window_footer':
          'Before pairing, open the pairing window in the Dashboard (Devices → Open 15 min).',
      'cancel_retry_pairing': 'Cancel / Retry pairing',
      'lan_detected_prefix': 'Detected LAN address:',
      'window_retry_hint':
          'If this display does not appear in the Dashboard, verify that the pairing window (Devices → Open 15 min) is open and press Cancel / Retry.',
      'err_invalid_qr':
          'Invalid Onboarding QR link (expected whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Enter the Server ID (required without a QR code, e.g. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'Invalid Direct Server URL: use http://... or https://...',
      'err_invalid_relay_url':
          'Invalid Relay Node URL: use http://... or https://...',
      'kiosk_unlock_title': 'Unlock Kiosk Mode',
      'kiosk_unlock_subtitle':
          'Enter the administrator password to exit Kiosk mode on this display.',
      'kiosk_password_hint': 'Kiosk Password',
      'kiosk_invalid_password': 'Invalid password',
      'cancel': 'Cancel',
      'unlock': 'Unlock',
      'sas_fingerprint_label': 'SAS Fingerprint:',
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
      'poc_button': 'تجربة تعدد المناطق',
      'server_id_required_label':
          'معرف الخادم * (مطلوب بدون QR، مثال srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'بدون عنوان مباشر، يبحث المشغل تلقائيًا عن الخادم في الشبكة المحلية عبر معرف الخادم.',
      'enrollment_token_label': 'رمز التسجيل QR (اختياري)',
      'qr_link_label': 'رابط QR للإعداد (whysignage://pair?...)',
      'hide_advanced': 'إخفاء العنوان المباشر / Relay',
      'show_advanced': 'إعدادات متقدمة (عنوان الشبكة / Relay خاص)',
      'direct_server_url_label':
          'عنوان الخادم المباشر (مثال http://192.168.1.50:8080)',
      'relay_url_label': 'عنوان عقدة Relay',
      'open_window_footer':
          'قبل الاقتران، افتح نافذة الاقتران في لوحة التحكم (الأجهزة ← فتح 15 دقيقة).',
      'cancel_retry_pairing': 'إلغاء / إعادة المحاولة',
      'lan_detected_prefix': 'العنوان المحلي المكتشف:',
      'window_retry_hint':
          'إذا لم تظهر الشاشة في لوحة التحكم، تأكد من فتح نافذة الاقتران ثم اضغط إلغاء / إعادة المحاولة.',
      'err_invalid_qr':
          'رابط QR غير صالح (المتوقع whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'أدخل معرف الخادم (مطلوب عند عدم استخدام QR، مثال srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'عنوان الخادم المباشر غير صالح: استخدم http://... أو https://...',
      'err_invalid_relay_url':
          'عنوان عقدة Relay غير صالح: استخدم http://... أو https://...',
      'kiosk_unlock_title': 'إلغاء قفل وضع الكشك',
      'kiosk_unlock_subtitle':
          'أدخل كلمة مرور المسؤول لتعطيل وضع الكشك على هذه الشاشة.',
      'kiosk_password_hint': 'كلمة مرور الكشك',
      'kiosk_invalid_password': 'كلمة المرور غير صحيحة',
      'cancel': 'إلغاء',
      'unlock': 'فتح القفل',
      'sas_fingerprint_label': 'بصمة التحقق SAS:',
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
      'poc_button': 'הדגמת ריבוי אזורים',
      'server_id_required_label':
          'מזהה שרת * (נדרש ללא QR, לדוגמה srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'ללא כתובת ישירה, הנגן מאתר אוטומטית את השרת ברשת המקומית באמצעות מזהה השרת.',
      'enrollment_token_label': 'אסימון רישום QR (אופציונלי)',
      'qr_link_label': 'קישור QR להגדרה (whysignage://pair?...)',
      'hide_advanced': 'הסתר כתובת ישירה / Relay',
      'show_advanced': 'הגדרות מתקדמות (כתובת LAN / Relay עצמאי)',
      'direct_server_url_label':
          'כתובת שרת ישירה (לדוגמה http://192.168.1.50:8080)',
      'relay_url_label': 'כתובת צומת Relay',
      'open_window_footer':
          'לפני הצימוד, פתח את חלון הצימוד בלוח הבקרה (מכשירים ← פתח ל-15 דקות).',
      'cancel_retry_pairing': 'בטל / נסה צימוד מחדש',
      'lan_detected_prefix': 'כתובת LAN שזוהתה:',
      'window_retry_hint':
          'אם המסך אינו מופיע בלוח הבקרה, ודא שחלון הצימוד פתוח ולחץ בטל / נסה מחדש.',
      'err_invalid_qr':
          'קישור QR לא תקין (צפוי whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'הזן מזהה שרת (חובה ללא קוד QR, לדוגמה srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'כתובת שרת ישירה לא תקינה: השתמש ב-http://... או https://...',
      'err_invalid_relay_url':
          'כתובת צומת Relay לא תקינה: השתמש ב-http://... או https://...',
      'kiosk_unlock_title': 'פתיחת מצב קיוסק',
      'kiosk_unlock_subtitle':
          'הזן סיסמת מנהל כדי לצאת ממצב קיוסק במסך זה.',
      'kiosk_password_hint': 'סיסמת קיוסק',
      'kiosk_invalid_password': 'סיסמה שגויה',
      'cancel': 'ביטול',
      'unlock': 'שחרר',
      'sas_fingerprint_label': 'טביעת אצבע SAS:',
    },
  };

  String tr(String key) =>
      _strings[localeCode]?[key] ?? _strings['en']?[key] ?? key;
}
