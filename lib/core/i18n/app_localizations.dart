import 'package:material_ui/material_ui.dart';

class AppLocalizations {
  final String localeCode;

  const AppLocalizations(this.localeCode);

  static const List<String> supportedLocales = [
    'it',
    'en',
    'es',
    'fr',
    'de',
    'pt-PT',
    'pt-BR',
    'pl',
    'ru',
    'zh',
    'hi',
    'ja',
    'ar',
    'he',
  ];

  static String normalize(String raw) {
    final norm = raw.trim().replaceAll('_', '-').toLowerCase();
    switch (norm) {
      case 'pt-br':
        return 'pt-BR';
      case 'pt-pt':
      case 'pt':
        return 'pt-PT';
      case 'zh-cn':
      case 'zh-hans':
        return 'zh';
      case 'ja':
      case 'ja-jp':
        return 'ja';
      default:
        if (supportedLocales.contains(norm)) return norm;
        final base = norm.split('-').first;
        return supportedLocales.contains(base) ? base : 'it';
    }
  }

  bool get isRtl => localeCode == 'ar' || localeCode == 'he';
  TextDirection get textDirection =>
      isRtl ? TextDirection.rtl : TextDirection.ltr;

  static const Map<String, Map<String, String>> _strings = {
    'it': {
      'boot_settings': 'Avvio automatico · Consenti a WhySignage di mostrarsi sopra altre app',
      'boot_granted': 'Avvio automatico · Permesso concesso',
      'boot_unavailable': 'Permesso di avvio non disponibile',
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
      'qr_scan_button': 'Scansiona QR',
      'standby_banner': 'STANDBY • Schermo OFF',
      'pdf_waiting_download': 'PDF in attesa di download',
      'wayfinder_title': 'Mappa Wayfinder',
      'wayfinder_waiting_sync': 'Edificio in attesa di sincronizzazione',
      'try_offline_demo': 'Prova Demo Offline',
      'offline_demo_badge': 'Demo Offline',
      'offline_demo_exit': 'Esci dalla Demo',
      'demo_scene_cafe': 'Caffetteria & Retail',
      'demo_scene_corporate': 'Lobby Aziendale',
    },
    'en': {
      'boot_settings': 'Auto-start · Allow WhySignage to display over other apps',
      'boot_granted': 'Auto-start · Permission granted',
      'boot_unavailable': 'Startup permission unavailable',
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
      'qr_scan_button': 'Scan QR',
      'standby_banner': 'STANDBY • Display OFF',
      'pdf_waiting_download': 'PDF waiting for download',
      'wayfinder_title': 'Wayfinder Map',
      'wayfinder_waiting_sync': 'Building waiting for sync',
      'try_offline_demo': 'Try Offline Demo',
      'offline_demo_badge': 'Offline Demo',
      'offline_demo_exit': 'Exit Demo',
      'demo_scene_cafe': 'Café & Retail',
      'demo_scene_corporate': 'Corporate Lobby',
    },
    'es': {
      'boot_settings': 'Inicio automático · Permite que WhySignage se muestre sobre otras aplicaciones',
      'boot_granted': 'Inicio automático · Permiso concedido',
      'boot_unavailable': 'Permiso de inicio no disponible',
      'app_title': 'WhySignage Player',
      'subtitle': 'Señalización Digital Multizona Zero-Config',
      'server_id': 'Server ID (ej. srv-k7x9-m2p4-9a8b)',
      'connect': 'Conectar y Generar Código',
      'quarantine_title': 'CUARENTENA ZERO-TRUST (PENDIENTE)',
      'quarantine_hint':
          'Introduce este código de confirmación en el Panel para aprobar esta pantalla:',
      'check_status': 'Verificar Estado de Aprobación',
      'waiting_content':
          'Esperando contenido publicado • Modo Offline-First activo',
      'revoked':
          'Dispositivo revocado por el administrador. Vuelve a emparejarlo.',
      'poc_button': 'PoC Multizona',
      'server_id_required_label':
          'Server ID * (obligatorio sin QR, ej. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Sin URL directa, el reproductor detecta automáticamente el servidor en la red LAN usando este Server ID.',
      'enrollment_token_label': 'Token de Registro QR (Opcional)',
      'qr_link_label': 'Enlace QR de Emparejamiento (whysignage://pair?...)',
      'hide_advanced': 'Ocultar URL directa / Relay',
      'show_advanced': 'Configuración avanzada (URL LAN / Relay propio)',
      'direct_server_url_label':
          'URL Directa del Servidor (ej. http://192.168.1.50:8080)',
      'relay_url_label': 'URL del Nodo Relay',
      'open_window_footer':
          'Antes de emparejar, abre la ventana en el Panel (Dispositivos → Abrir 15 min).',
      'cancel_retry_pairing': 'Cancelar / Reintentar emparejamiento',
      'lan_detected_prefix': 'Dirección LAN detectada:',
      'window_retry_hint':
          'Si esta pantalla no aparece en el Panel, verifica que la ventana de emparejamiento esté abierta y pulsa Cancelar / Reintentar.',
      'err_invalid_qr':
          'Enlace QR inválido (se esperaba whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Introduce el Server ID (obligatorio sin código QR, ej. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'URL Directa inválida: usa http://... o https://...',
      'err_invalid_relay_url':
          'URL del Nodo Relay inválida: usa http://... o https://...',
      'kiosk_unlock_title': 'Desbloquear Modo Kiosko',
      'kiosk_unlock_subtitle':
          'Introduce la contraseña de administrador para salir del modo Kiosko.',
      'kiosk_password_hint': 'Contraseña Kiosko',
      'kiosk_invalid_password': 'Contraseña incorrecta',
      'cancel': 'Cancelar',
      'unlock': 'Desbloquear',
      'sas_fingerprint_label': 'Huella SAS:',
      'qr_scan_button': 'Escanear QR',
      'standby_banner': 'ESPERA • Pantalla apagada',
      'pdf_waiting_download': 'PDF esperando descarga',
      'wayfinder_title': 'Mapa Wayfinder',
      'wayfinder_waiting_sync': 'Edificio pendiente de sincronización',
      'try_offline_demo': 'Probar Demo Offline',
      'offline_demo_badge': 'Demo Offline',
      'offline_demo_exit': 'Salir de Demo',
      'demo_scene_cafe': 'Café y Retail',
      'demo_scene_corporate': 'Lobby Corporativo',
    },
    'fr': {
      'boot_settings': 'Démarrage automatique · Autoriser WhySignage à se superposer aux autres applications',
      'boot_granted': 'Démarrage automatique · Autorisation accordée',
      'boot_unavailable': 'Autorisation de démarrage indisponible',
      'app_title': 'WhySignage Player',
      'subtitle': 'Affichage Dynamique Multizone Zero-Config',
      'server_id': 'Server ID (ex. srv-k7x9-m2p4-9a8b)',
      'connect': 'Connecter et Générer le Code',
      'quarantine_title': 'QUARANTAINE ZERO-TRUST (EN ATTENTE)',
      'quarantine_hint':
          'Saisissez ce code de confirmation dans le Tableau de bord pour approuver cet écran :',
      'check_status': 'Vérifier l’Approbation',
      'waiting_content':
          'En attente de contenu publié • Mode Offline-First actif',
      'revoked':
          'Appareil révoqué par l’administrateur. Veuillez l’associer de nouveau.',
      'poc_button': 'Démo Multizone',
      'server_id_required_label':
          'Server ID * (requis sans QR, ex. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Sans URL directe, le lecteur découvre automatiquement le serveur sur le réseau local via ce Server ID.',
      'enrollment_token_label': 'Jeton d’Enrôlement QR (Optionnel)',
      'qr_link_label': 'Lien QR d’Association (whysignage://pair?...)',
      'hide_advanced': 'Masquer l’URL directe / Relay',
      'show_advanced': 'Configuration avancée (URL LAN / Relay dédié)',
      'direct_server_url_label':
          'URL Directe du Serveur (ex. http://192.168.1.50:8080)',
      'relay_url_label': 'URL du Nœud Relay',
      'open_window_footer':
          'Avant d’associer, ouvrez la fenêtre dans le Tableau de bord (Écrans → Ouvrir 15 min).',
      'cancel_retry_pairing': 'Annuler / Réessayer l’association',
      'lan_detected_prefix': 'Adresse LAN détectée :',
      'window_retry_hint':
          'Si cet écran n’apparaît pas, vérifiez que la fenêtre d’association est ouverte puis cliquez sur Annuler / Réessayer.',
      'err_invalid_qr':
          'Lien QR invalide (attendu whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Saisissez le Server ID (requis sans QR code, ex. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'URL directe invalide : utilisez http://... ou https://...',
      'err_invalid_relay_url':
          'URL Relay invalide : utilisez http://... ou https://...',
      'kiosk_unlock_title': 'Déverrouiller le Mode Kiosque',
      'kiosk_unlock_subtitle':
          'Saisissez le mot de passe administrateur pour quitter le mode Kiosque.',
      'kiosk_password_hint': 'Mot de passe Kiosque',
      'kiosk_invalid_password': 'Mot de passe invalide',
      'cancel': 'Annuler',
      'unlock': 'Déverrouiller',
      'sas_fingerprint_label': 'Empreinte SAS :',
      'qr_scan_button': 'Scanner le QR',
      'standby_banner': 'VEILLE • Écran éteint',
      'pdf_waiting_download': 'PDF en attente de téléchargement',
      'wayfinder_title': 'Carte Wayfinder',
      'wayfinder_waiting_sync': 'Bâtiment en attente de synchronisation',
      'try_offline_demo': 'Essayer la Démo Hors Ligne',
      'offline_demo_badge': 'Démo Hors Ligne',
      'offline_demo_exit': 'Quitter la Démo',
      'demo_scene_cafe': 'Café & Boutique',
      'demo_scene_corporate': 'Accueil Entreprise',
    },
    'de': {
      'boot_settings': 'Autostart · WhySignage über anderen Apps einblenden lassen',
      'boot_granted': 'Autostart · Berechtigung erteilt',
      'boot_unavailable': 'Autostart-Berechtigung nicht verfügbar',
      'app_title': 'WhySignage Player',
      'subtitle': 'Zero-Config Store-First Digital Signage',
      'server_id': 'Server ID (z. B. srv-k7x9-m2p4-9a8b)',
      'connect': 'Verbinden & Code erzeugen',
      'quarantine_title': 'ZERO-TRUST-QUARANTÄNE (AUSSTEHEND)',
      'quarantine_hint':
          'Geben Sie diesen Bestätigungscode im Dashboard ein, um dieses Display freizugeben:',
      'check_status': 'Freigabestatus prüfen',
      'waiting_content':
          'Warte auf veröffentlichte Inhalte • Offline-First-Modus aktiv',
      'revoked':
          'Gerät vom Administrator widerrufen. Bitte erneut koppeln.',
      'poc_button': 'Multizonen-PoC',
      'server_id_required_label':
          'Server ID * (ohne QR erforderlich, z. B. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Ohne direkte URL sucht der Player den Server automatisch anhand dieser Server ID im LAN.',
      'enrollment_token_label': 'QR-Registrierungs-Token (Optional)',
      'qr_link_label': 'Onboarding-QR-Link (whysignage://pair?...)',
      'hide_advanced': 'Direkte URL / Relay ausblenden',
      'show_advanced': 'Erweiterte Einrichtung (LAN-URL / Self-Hosted Relay)',
      'direct_server_url_label':
          'Direkte Server-URL (z. B. http://192.168.1.50:8080)',
      'relay_url_label': 'Relay-Knoten-URL',
      'open_window_footer':
          'Öffnen Sie vor dem Koppeln das Fenster im Dashboard (Displays → 15 Min. öffnen).',
      'cancel_retry_pairing': 'Abbrechen / Kopplung wiederholen',
      'lan_detected_prefix': 'Erkannte LAN-Adresse:',
      'window_retry_hint':
          'Falls das Display nicht erscheint, prüfen Sie das Kopplungsfenster und tippen Sie auf Abbrechen / Wiederholen.',
      'err_invalid_qr':
          'Ungültiger QR-Link (erwartet whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Server ID eingeben (ohne QR-Code erforderlich, z. B. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'Ungültige Server-URL: http://... oder https://... verwenden.',
      'err_invalid_relay_url':
          'Ungültige Relay-URL: http://... oder https://... verwenden.',
      'kiosk_unlock_title': 'Kiosk-Modus entsperren',
      'kiosk_unlock_subtitle':
          'Geben Sie das Administrator-Passwort ein, um den Kiosk-Modus zu beenden.',
      'kiosk_password_hint': 'Kiosk-Passwort',
      'kiosk_invalid_password': 'Ungültiges Passwort',
      'cancel': 'Abbrechen',
      'unlock': 'Entsperren',
      'sas_fingerprint_label': 'SAS-Fingerabdruck:',
      'qr_scan_button': 'QR scannen',
      'standby_banner': 'STANDBY • Display AUS',
      'pdf_waiting_download': 'PDF wartet auf Download',
      'wayfinder_title': 'Wayfinder-Karte',
      'wayfinder_waiting_sync': 'Gebäude wartet auf Synchronisierung',
      'try_offline_demo': 'Offline-Demo testen',
      'offline_demo_badge': 'Offline-Demo',
      'offline_demo_exit': 'Demo beenden',
      'demo_scene_cafe': 'Café & Retail',
      'demo_scene_corporate': 'Firmenlobby',
    },
    'pt-PT': {
      'boot_settings': 'Arranque automático · Permitir que o WhySignage apareça sobre outras aplicações',
      'boot_granted': 'Arranque automático · Permissão concedida',
      'boot_unavailable': 'Permissão de arranque indisponível',
      'app_title': 'WhySignage Player',
      'subtitle': 'Sinalética Digital Multizona Zero-Config',
      'server_id': 'Server ID (ex. srv-k7x9-m2p4-9a8b)',
      'connect': 'Ligar e Gerar Código',
      'quarantine_title': 'QUARENTENA ZERO-TRUST (POR APROVAR)',
      'quarantine_hint':
          'Introduza este código de confirmação no Painel para aprovar este ecrã:',
      'check_status': 'Verificar Estado de Aprovação',
      'waiting_content':
          'A aguardar conteúdo publicado • Modo Offline-First ativo',
      'revoked':
          'Dispositivo revogado pelo administrador. Efetue um novo emparelhamento.',
      'poc_button': 'PoC Multizona',
      'server_id_required_label':
          'Server ID * (obrigatório sem QR, ex. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Sem URL direto, o leitor deteta automaticamente o servidor na rede local através deste Server ID.',
      'enrollment_token_label': 'Token de Registo QR (Opcional)',
      'qr_link_label': 'Ligação QR de Emparelhamento (whysignage://pair?...)',
      'hide_advanced': 'Ocultar URL direto / Relay',
      'show_advanced': 'Configuração avançada (URL LAN / Relay próprio)',
      'direct_server_url_label':
          'URL Direto do Servidor (ex. http://192.168.1.50:8080)',
      'relay_url_label': 'URL do Nó Relay',
      'open_window_footer':
          'Antes de emparelhar, abra a janela no Painel (Ecrãs → Abrir 15 min).',
      'cancel_retry_pairing': 'Cancelar / Tentar novamente',
      'lan_detected_prefix': 'Endereço LAN detetado:',
      'window_retry_hint':
          'Se este ecrã não aparecer no Painel, confirme se a janela de emparelhamento está aberta e prima Cancelar / Tentar novamente.',
      'err_invalid_qr':
          'Ligação QR inválida (esperado whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Introduza o Server ID (obrigatório sem código QR, ex. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'URL direto inválido: utilize http://... ou https://...',
      'err_invalid_relay_url':
          'URL do Nó Relay inválido: utilize http://... ou https://...',
      'kiosk_unlock_title': 'Desbloquear Modo Quiosque',
      'kiosk_unlock_subtitle':
          'Introduza a palavra-passe de administrador para sair do modo Quiosque.',
      'kiosk_password_hint': 'Palavra-passe Quiosque',
      'kiosk_invalid_password': 'Palavra-passe inválida',
      'cancel': 'Cancelar',
      'unlock': 'Desbloquear',
      'sas_fingerprint_label': 'Impressão Digital SAS:',
      'qr_scan_button': 'Ler QR',
      'standby_banner': 'STANDBY • Ecrã desligado',
      'pdf_waiting_download': 'PDF a aguardar transferência',
      'wayfinder_title': 'Mapa Wayfinder',
      'wayfinder_waiting_sync': 'Edifício a aguardar sincronização',
      'try_offline_demo': 'Experimentar Demo Offline',
      'offline_demo_badge': 'Demo Offline',
      'offline_demo_exit': 'Sair da Demo',
      'demo_scene_cafe': 'Café & Retalho',
      'demo_scene_corporate': 'Receção Corporativa',
    },
    'pt-BR': {
      'boot_settings': 'Início automático · Permitir que o WhySignage apareça sobre outros apps',
      'boot_granted': 'Início automático · Permissão concedida',
      'boot_unavailable': 'Permissão de início indisponível',
      'app_title': 'WhySignage Player',
      'subtitle': 'Sinalização Digital Multizona Zero-Config',
      'server_id': 'Server ID (ex. srv-k7x9-m2p4-9a8b)',
      'connect': 'Conectar e Gerar Código',
      'quarantine_title': 'QUARENTENA ZERO-TRUST (PENDENTE)',
      'quarantine_hint':
          'Digite este código de confirmação no Painel para aprovar esta tela:',
      'check_status': 'Verificar Status de Aprovação',
      'waiting_content':
          'Aguardando conteúdo publicado • Modo Offline-First ativo',
      'revoked':
          'Dispositivo revogado pelo administrador. Pareie novamente.',
      'poc_button': 'PoC Multizona',
      'server_id_required_label':
          'Server ID * (obrigatório sem QR, ex. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Sem URL direta, o player encontra automaticamente o servidor na rede local usando este Server ID.',
      'enrollment_token_label': 'Token de Cadastro QR (Opcional)',
      'qr_link_label': 'Link QR de Pareamento (whysignage://pair?...)',
      'hide_advanced': 'Ocultar URL direta / Relay',
      'show_advanced': 'Configuração avançada (URL LAN / Relay próprio)',
      'direct_server_url_label':
          'URL Direta do Servidor (ex. http://192.168.1.50:8080)',
      'relay_url_label': 'URL do Nó Relay',
      'open_window_footer':
          'Antes de parear, abra a janela no Painel (Telas → Abrir 15 min).',
      'cancel_retry_pairing': 'Cancelar / Tentar novamente',
      'lan_detected_prefix': 'Endereço LAN detectado:',
      'window_retry_hint':
          'Se esta tela não aparecer no Painel, verifique se a janela de pareamento está aberta e toque em Cancelar / Tentar novamente.',
      'err_invalid_qr':
          'Link QR inválido (esperado whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Digite o Server ID (obrigatório sem QR code, ex. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'URL direta inválida: use http://... ou https://...',
      'err_invalid_relay_url':
          'URL do Nó Relay inválida: use http://... ou https://...',
      'kiosk_unlock_title': 'Desbloquear Modo Quiosque',
      'kiosk_unlock_subtitle':
          'Digite a senha de administrador para sair do modo Quiosque nesta tela.',
      'kiosk_password_hint': 'Senha do Quiosque',
      'kiosk_invalid_password': 'Senha inválida',
      'cancel': 'Cancelar',
      'unlock': 'Desbloquear',
      'sas_fingerprint_label': 'Impressão Digital SAS:',
      'qr_scan_button': 'Escanear QR',
      'standby_banner': 'STANDBY • Tela desligada',
      'pdf_waiting_download': 'PDF aguardando download',
      'wayfinder_title': 'Mapa Wayfinder',
      'wayfinder_waiting_sync': 'Edifício aguardando sincronização',
      'try_offline_demo': 'Testar Demo Offline',
      'offline_demo_badge': 'Demo Offline',
      'offline_demo_exit': 'Sair da Demo',
      'demo_scene_cafe': 'Café & Varejo',
      'demo_scene_corporate': 'Lobby Corporativo',
    },
    'pl': {
      'boot_settings': 'Autostart · Zezwól WhySignage na wyświetlanie nad innymi aplikacjami',
      'boot_granted': 'Autostart · Przyznano uprawnienie',
      'boot_unavailable': 'Uprawnienie autostartu niedostępne',
      'app_title': 'WhySignage Player',
      'subtitle': 'Cyfrowe Oznakowanie Wielostrefowe Zero-Config',
      'server_id': 'Server ID (np. srv-k7x9-m2p4-9a8b)',
      'connect': 'Połącz i wygeneruj kod',
      'quarantine_title': 'KWARANTANNA ZERO-TRUST (OCZEKUJE)',
      'quarantine_hint':
          'Wpisz ten kod potwierdzenia w Panelu, aby zatwierdzić ekran:',
      'check_status': 'Sprawdź status zatwierdzenia',
      'waiting_content':
          'Oczekiwanie na opublikowaną treść • Tryb Offline-First aktywny',
      'revoked': 'Urządzenie unieważnione przez administratora. Sparuj ponownie.',
      'poc_button': 'PoC Wielostrefowy',
      'server_id_required_label':
          'Server ID * (wymagany bez QR, np. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Bez bezpośredniego adresu URL odtwarzacz automatycznie wykryje serwer w sieci LAN za pomocą Server ID.',
      'enrollment_token_label': 'Token rejestracji QR (Opcjonalny)',
      'qr_link_label': 'Link QR parowania (whysignage://pair?...)',
      'hide_advanced': 'Ukryj bezpośredni URL / Relay',
      'show_advanced': 'Zaawansowane ustawienia (URL LAN / Własny Relay)',
      'direct_server_url_label':
          'Bezpośredni URL serwera (np. http://192.168.1.50:8080)',
      'relay_url_label': 'URL węzła Relay',
      'open_window_footer':
          'Przed parowaniem otwórz okno w Panelu (Urządzenia → Otwórz 15 min).',
      'cancel_retry_pairing': 'Anuluj / Ponów parowanie',
      'lan_detected_prefix': 'Wykryty adres LAN:',
      'window_retry_hint':
          'Jeśli ekran nie pojawia się w Panelu, sprawdź czy okno parowania jest otwarte i kliknij Anuluj / Ponów.',
      'err_invalid_qr':
          'Nieprawidłowy link QR (oczekiwano whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Podaj Server ID (wymagane bez kodu QR, np. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'Nieprawidłowy adres serwera: użyj http://... lub https://...',
      'err_invalid_relay_url':
          'Nieprawidłowy adres Relay: użyj http://... lub https://...',
      'kiosk_unlock_title': 'Odblokuj Tryb Kiosk',
      'kiosk_unlock_subtitle':
          'Wpisz hasło administratora, aby wyjść z trybu Kiosk.',
      'kiosk_password_hint': 'Hasło Kiosk',
      'kiosk_invalid_password': 'Nieprawidłowe hasło',
      'cancel': 'Anuluj',
      'unlock': 'Odblokuj',
      'sas_fingerprint_label': 'Odcisk SAS:',
      'qr_scan_button': 'Skanuj QR',
      'standby_banner': 'CZUWANIE • Ekran WYŁ.',
      'pdf_waiting_download': 'Plik PDF oczekuje na pobranie',
      'wayfinder_title': 'Mapa Wayfinder',
      'wayfinder_waiting_sync': 'Budynek oczekuje na synchronizację',
      'try_offline_demo': 'Wypróbuj Demo Offline',
      'offline_demo_badge': 'Demo Offline',
      'offline_demo_exit': 'Zakończ Demo',
      'demo_scene_cafe': 'Kawiarnia i Sklep',
      'demo_scene_corporate': 'Lobby Firmowe',
    },
    'ru': {
      'boot_settings': 'Автозапуск · Разрешите WhySignage отображаться поверх других приложений',
      'boot_granted': 'Автозапуск · Разрешение получено',
      'boot_unavailable': 'Разрешение автозапуска недоступно',
      'app_title': 'WhySignage Player',
      'subtitle': 'Мультизонный Digital Signage Zero-Config',
      'server_id': 'Server ID (напр. srv-k7x9-m2p4-9a8b)',
      'connect': 'Подключить и создать код',
      'quarantine_title': 'КАРАНТИН ZERO-TRUST (ОЖИДАНИЕ)',
      'quarantine_hint':
          'Введите этот код подтверждения в панели управления, чтобы одобрить экран:',
      'check_status': 'Проверить статус одобрения',
      'waiting_content':
          'Ожидание контента • Активен автономный режим Offline-First',
      'revoked': 'Устройство отозвано администратором. Выполните привязку снова.',
      'poc_button': 'Мультизона PoC',
      'server_id_required_label':
          'Server ID * (обязателен без QR, напр. srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint':
          'Без прямого URL плеер автоматически найдёт сервер в локальной сети по этому Server ID.',
      'enrollment_token_label': 'Токен регистрации QR (Необязательно)',
      'qr_link_label': 'QR-ссылка привязки (whysignage://pair?...)',
      'hide_advanced': 'Скрыть прямой URL / Relay',
      'show_advanced': 'Расширенные настройки (LAN URL / свой Relay)',
      'direct_server_url_label':
          'Прямой URL сервера (напр. http://192.168.1.50:8080)',
      'relay_url_label': 'URL узла Relay',
      'open_window_footer':
          'Перед привязкой откройте окно в панели (Устройства → Открыть 15 мин).',
      'cancel_retry_pairing': 'Отмена / Повторить привязку',
      'lan_detected_prefix': 'Обнаружен адрес LAN:',
      'window_retry_hint':
          'Если экран не появился в панели, убедитесь что окно привязки открыто и нажмите Отмена / Повторить.',
      'err_invalid_qr':
          'Неверная QR-ссылка (ожидалось whysignage://pair?server_id=...).',
      'err_missing_server_id':
          'Введите Server ID (обязателен без QR-кода, напр. srv-xxxx-xxxx-xxxx).',
      'err_invalid_server_url':
          'Неверный URL сервера: используйте http://... или https://...',
      'err_invalid_relay_url':
          'Неверный URL Relay: используйте http://... или https://...',
      'kiosk_unlock_title': 'Разблокировать режим киоска',
      'kiosk_unlock_subtitle':
          'Введите пароль администратора для выхода из режима киоска.',
      'kiosk_password_hint': 'Пароль киоска',
      'kiosk_invalid_password': 'Неверный пароль',
      'cancel': 'Отмена',
      'unlock': 'Разблокировать',
      'sas_fingerprint_label': 'Отпечаток SAS:',
      'qr_scan_button': 'Сканировать QR',
      'standby_banner': 'РЕЖИМ ОЖИДАНИЯ • Экран ВЫКЛ.',
      'pdf_waiting_download': 'PDF ожидает загрузки',
      'wayfinder_title': 'Карта навигации Wayfinder',
      'wayfinder_waiting_sync': 'Здание ожидает синхронизации',
      'try_offline_demo': 'Офлайн-демо',
      'offline_demo_badge': 'Офлайн-демо',
      'offline_demo_exit': 'Выйти из демо',
      'demo_scene_cafe': 'Кафе и Ритейл',
      'demo_scene_corporate': 'Корп. лобби',
    },
    'zh': {
      'boot_settings': '自动启动 · 允许 WhySignage 显示在其他应用上层',
      'boot_granted': '自动启动 · 已授权',
      'boot_unavailable': '无法设置启动权限',
      'app_title': 'WhySignage 播放器',
      'subtitle': '零配置多区域数字标牌系统',
      'server_id': '服务器 ID（如 srv-k7x9-m2p4-9a8b）',
      'connect': '连接并生成配对码',
      'quarantine_title': '零信任隔离区（等待批准）',
      'quarantine_hint': '请在控制台输入以下确认码以批准此屏幕：',
      'check_status': '检查批准状态',
      'waiting_content': '正在等待发布内容 • 离线优先模式已开启',
      'revoked': '设备已被管理员吊销，请重新配对。',
      'poc_button': '多区域演示',
      'server_id_required_label': '服务器 ID *（无二维码时必填，如 srv-k7x9-m2p4-9a8b）',
      'lan_discovery_hint': '未指定直连 URL 时，播放器将通过此服务器 ID 在局域网内自动发现服务器。',
      'enrollment_token_label': 'QR 注册令牌（可选）',
      'qr_link_label': '配对二维码链接 (whysignage://pair?...)',
      'hide_advanced': '隐藏直连 URL / Relay',
      'show_advanced': '高级设置（局域网 URL / 自建 Relay）',
      'direct_server_url_label': '服务器直连 URL（如 http://192.168.1.50:8080）',
      'relay_url_label': 'Relay 节点 URL',
      'open_window_footer': '配对前请在控制台开启配对窗口（设备 → 开启 15 分钟）。',
      'cancel_retry_pairing': '取消 / 重试配对',
      'lan_detected_prefix': '已检测到局域网地址：',
      'window_retry_hint': '若屏幕未在控制台显示，请确认配对窗口已开启后点击“取消 / 重试”。',
      'err_invalid_qr': '无效的配对二维码链接（应为 whysignage://pair?server_id=...）。',
      'err_missing_server_id': '请输入服务器 ID（无二维码时必填，如 srv-xxxx-xxxx-xxxx）。',
      'err_invalid_server_url': '无效的服务器直连 URL：请使用 http://... 或 https://...',
      'err_invalid_relay_url': '无效的 Relay 节点 URL：请使用 http://... 或 https://...',
      'kiosk_unlock_title': '解锁 Kiosk 模式',
      'kiosk_unlock_subtitle': '请输入管理员密码以退出此屏幕的 Kiosk 模式。',
      'kiosk_password_hint': 'Kiosk 密码',
      'kiosk_invalid_password': '密码错误',
      'cancel': '取消',
      'unlock': '解锁',
      'sas_fingerprint_label': 'SAS 指纹：',
      'qr_scan_button': '扫描二维码',
      'standby_banner': '待机 • 屏幕已关闭',
      'pdf_waiting_download': 'PDF 等待下载',
      'wayfinder_title': 'Wayfinder 导视地图',
      'wayfinder_waiting_sync': '建筑数据等待同步',
      'try_offline_demo': '试用离线演示',
      'offline_demo_badge': '离线演示',
      'offline_demo_exit': '退出演示',
      'demo_scene_cafe': '咖啡与零售',
      'demo_scene_corporate': '企业大堂',
    },
    'hi': {
      'boot_settings': 'स्वचालित शुरुआत · WhySignage को अन्य ऐप्स के ऊपर दिखने दें',
      'boot_granted': 'स्वचालित शुरुआत · अनुमति मिली',
      'boot_unavailable': 'स्टार्टअप की अनुमति उपलब्ध नहीं है',
      'app_title': 'WhySignage प्लेयर',
      'subtitle': 'ज़ीरो-कॉन्फ़िग मल्टी-ज़ोन डिजिटल साइनेज',
      'server_id': 'सर्वर ID (जैसे srv-k7x9-m2p4-9a8b)',
      'connect': 'कनेक्ट करें और कोड बनाएँ',
      'quarantine_title': 'ज़ीरो-ट्रस्ट क्वारंटाइन (अनुमोदन प्रतीक्षित)',
      'quarantine_hint': 'इस स्क्रीन को स्वीकृत करने के लिए डैशबोर्ड में यह पुष्टिकरण कोड दर्ज करें:',
      'check_status': 'अनुमोदन स्थिति जाँचें',
      'waiting_content': 'प्रकाशित सामग्री की प्रतीक्षा • ऑफ़लाइन-प्रथम मोड सक्रिय',
      'revoked': 'व्यवस्थापक द्वारा डिवाइस निरस्त किया गया। कृपया पुनः पेयर करें।',
      'poc_button': 'मल्टीज़ोन डेमो',
      'server_id_required_label': 'सर्वर ID * (QR के बिना आवश्यक, जैसे srv-k7x9-m2p4-9a8b)',
      'lan_discovery_hint': 'सीधे URL के बिना, प्लेयर इस सर्वर ID से LAN पर सर्वर स्वतः खोज लेता है।',
      'enrollment_token_label': 'QR नामांकन टोकन (वैकल्पिक)',
      'qr_link_label': 'ऑनबोर्डिंग QR लिंक (whysignage://pair?...)',
      'hide_advanced': 'सीधा URL / Relay छिपाएँ',
      'show_advanced': 'उन्नत सेटअप (LAN URL / स्व-होस्टेड Relay)',
      'direct_server_url_label': 'सीधा सर्वर URL (जैसे http://192.168.1.50:8080)',
      'relay_url_label': 'Relay नोड URL',
      'open_window_footer': 'पेयरिंग से पहले डैशबोर्ड में विंडो खोलें (डिवाइस → 15 मिनट खोलें)।',
      'cancel_retry_pairing': 'रद्द करें / पुनः प्रयास करें',
      'lan_detected_prefix': 'पता चला LAN पता:',
      'window_retry_hint': 'यदि स्क्रीन डैशबोर्ड में न दिखे, तो पेयरिंग विंडो की जाँच करें और रद्द करें / पुनः प्रयास करें दबाएँ।',
      'err_invalid_qr': 'अमान्य QR लिंक (अपेक्षित whysignage://pair?server_id=...)।',
      'err_missing_server_id': 'सर्वर ID दर्ज करें (QR कोड के बिना आवश्यक)।',
      'err_invalid_server_url': 'अमान्य सीधा सर्वर URL: http://... या https://... उपयोग करें।',
      'err_invalid_relay_url': 'अमान्य Relay नोड URL: http://... या https://... उपयोग करें।',
      'kiosk_unlock_title': 'कियोस्क मोड अनलॉक करें',
      'kiosk_unlock_subtitle': 'इस स्क्रीन से कियोस्क मोड बंद करने के लिए व्यवस्थापक पासवर्ड दर्ज करें।',
      'kiosk_password_hint': 'कियोस्क पासवर्ड',
      'kiosk_invalid_password': 'गलत पासवर्ड',
      'cancel': 'रद्द करें',
      'unlock': 'अनलॉक करें',
      'sas_fingerprint_label': 'SAS फ़िंगरप्रिंट:',
      'qr_scan_button': 'QR स्कैन करें',
      'standby_banner': 'स्टैंडबाय • डिस्प्ले बंद',
      'pdf_waiting_download': 'PDF डाउनलोड की प्रतीक्षा में',
      'wayfinder_title': 'Wayfinder मानचित्र',
      'wayfinder_waiting_sync': 'भवन सिंक की प्रतीक्षा में',
      'try_offline_demo': 'ऑफ़लाइन डेमो आज़माएँ',
      'offline_demo_badge': 'ऑफ़लाइन डेमो',
      'offline_demo_exit': 'डेमो बंद करें',
      'demo_scene_cafe': 'कैफ़े और रिटेल',
      'demo_scene_corporate': 'कॉर्पोरेट लॉबी',
    },
    'ja': {
      'boot_settings': '自動起動 · WhySignage の他のアプリの上への表示を許可',
      'boot_granted': '自動起動 · 許可済み',
      'boot_unavailable': '起動権限を設定できません',
      'app_title': 'WhySignage プレーヤー',
      'subtitle': 'ゼロ設定・マルチゾーン対応デジタルサイネージ',
      'server_id': 'サーバー ID（例: srv-k7x9-m2p4-9a8b）',
      'connect': '接続してコードを生成',
      'quarantine_title': 'ゼロトラスト隔離（承認待ち）',
      'quarantine_hint': 'ダッシュボードにこの確認コードを入力して画面を承認してください：',
      'check_status': '承認ステータスを確認',
      'waiting_content': '配信コンテンツ待機中 • オフライン優先モード有効',
      'revoked': '管理者によりデバイスが失効されました。再ペアリングしてください。',
      'poc_button': 'マルチゾーン PoC',
      'server_id_required_label': 'サーバー ID *（QR なしの場合は必須、例: srv-k7x9-m2p4-9a8b）',
      'lan_discovery_hint': '直接 URL を指定しない場合、このサーバー ID を使って LAN 上のサーバーを自動検出します。',
      'enrollment_token_label': 'QR 登録トークン（任意）',
      'qr_link_label': 'オンボーディング QR リンク (whysignage://pair?...)',
      'hide_advanced': '直接 URL / Relay を隠す',
      'show_advanced': '詳細設定（LAN URL / 自社 Relay）',
      'direct_server_url_label': 'サーバー直接 URL（例: http://192.168.1.50:8080）',
      'relay_url_label': 'Relay ノード URL',
      'open_window_footer': 'ペアリング前にダッシュボードで受付ウィンドウを開いてください（デバイス → 15分開く）。',
      'cancel_retry_pairing': 'キャンセル / 再ペアリング',
      'lan_detected_prefix': '検出された LAN アドレス:',
      'window_retry_hint': 'ダッシュボードに表示されない場合は受付ウィンドウが開いているか確認し、キャンセル / 再試行を押してください。',
      'err_invalid_qr': '無効な QR リンクです（whysignage://pair?server_id=... が必要です）。',
      'err_missing_server_id': 'サーバー ID を入力してください（QR コードなしの場合は必須）。',
      'err_invalid_server_url': '無効なサーバー URL です：http://... または https://... を使用してください。',
      'err_invalid_relay_url': '無効な Relay URL です：http://... または https://... を使用してください。',
      'kiosk_unlock_title': 'キオスクモードの解除',
      'kiosk_unlock_subtitle': 'キオスクモードを終了するには管理者パスワードを入力してください。',
      'kiosk_password_hint': 'キオスクパスワード',
      'kiosk_invalid_password': 'パスワードが正しくありません',
      'cancel': 'キャンセル',
      'unlock': 'ロック解除',
      'sas_fingerprint_label': 'SAS フィンガープリント:',
      'qr_scan_button': 'QR をスキャン',
      'standby_banner': 'スタンバイ • 画面 OFF',
      'pdf_waiting_download': 'PDF ダウンロード待機中',
      'wayfinder_title': 'Wayfinder マップ',
      'wayfinder_waiting_sync': '建物データ同期待機中',
      'try_offline_demo': 'オフラインデモを試す',
      'offline_demo_badge': 'オフラインデモ',
      'offline_demo_exit': 'デモを終了',
      'demo_scene_cafe': 'カフェ＆リテール',
      'demo_scene_corporate': '企業ロビー',
    },
    'ar': {
      'boot_settings': 'بدء تلقائي · اسمح بعرض WhySignage فوق التطبيقات الأخرى',
      'boot_granted': 'بدء تلقائي · تم منح الإذن',
      'boot_unavailable': 'إذن التشغيل غير متاح',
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
      'qr_scan_button': 'مسح رمز QR',
      'standby_banner': 'وضع الاستعداد • الشاشة مطفأة',
      'pdf_waiting_download': 'ملف PDF بانتظار التنزيل',
      'wayfinder_title': 'خريطة Wayfinder',
      'wayfinder_waiting_sync': 'المبنى بانتظار المزامنة',
      'try_offline_demo': 'تجربة العرض دون اتصال',
      'offline_demo_badge': 'عرض دون اتصال',
      'offline_demo_exit': 'إنهاء العرض',
      'demo_scene_cafe': 'مقهى وتجزئة',
      'demo_scene_corporate': 'بهو الشركات',
    },
    'he': {
      'boot_settings': 'הפעלה אוטומטית · אפשרו ל־WhySignage להופיע מעל אפליקציות אחרות',
      'boot_granted': 'הפעלה אוטומטית · ההרשאה ניתנה',
      'boot_unavailable': 'הרשאת הפעלה לא זמינה',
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
      'qr_scan_button': 'סרוק QR',
      'standby_banner': 'המתנה • מסך כבוי',
      'pdf_waiting_download': 'קובץ PDF ממתין להורדה',
      'wayfinder_title': 'מפת Wayfinder',
      'wayfinder_waiting_sync': 'הבניין ממתין לסנכרון',
      'try_offline_demo': 'נסה הדגמה לא מקוונת',
      'offline_demo_badge': 'הדגמה לא מקוונת',
      'offline_demo_exit': 'צא מההדגמה',
      'demo_scene_cafe': 'בית קפה וקמעונאות',
      'demo_scene_corporate': 'לובי ארגוני',
    },
  };

  String tr(String key) {
    final norm = normalize(localeCode);
    return _strings[norm]?[key] ?? _strings['en']?[key] ?? key;
  }
}
