#include "signage_webview_plugin.h"

#include <cairo/cairo.h>
#include <gtk/gtk.h>
#include <webkit2/webkit2.h>

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace {

constexpr const char* kChannelName = "whysignage/linux_webview";
constexpr const char* kBridgeHandlerName = "__wsLinuxBridgeMessage";
constexpr int kMinViewDimension = 1;
constexpr int kMaxViewDimension = 4096;
constexpr guint kSnapshotIntervalMs = 33;  // ~30 FPS reliable offscreen capture.

constexpr const char* kBridgeShimJs = R"JS(
(function () {
  function forward(msg) {
    if (!window.webkit || !window.webkit.messageHandlers ||
        !window.webkit.messageHandlers.__wsLinuxBridgeMessage ||
        typeof window.webkit.messageHandlers.__wsLinuxBridgeMessage.postMessage !== 'function') {
      return;
    }
    var raw = typeof msg === 'string' ? msg : JSON.stringify(msg);
    try {
      var p = window.webkit.messageHandlers.__wsLinuxBridgeMessage.postMessage(raw);
      if (p && typeof p.catch === 'function') {
        p.catch(function () {});
      }
    } catch (_) {}
  }
  var channel = Object.freeze({ postMessage: forward });
  try {
    Object.defineProperty(window, 'WhySignageBridge', {
      value: channel,
      writable: false,
      configurable: false,
      enumerable: false
    });
  } catch (_) {
    window.WhySignageBridge = channel;
  }
  try {
    Object.defineProperty(window, 'WhySignageNative', {
      value: channel,
      writable: false,
      configurable: false,
      enumerable: false
    });
  } catch (_) {
    window.WhySignageNative = channel;
  }
})();
)JS";

std::string NormalizeOrigin(const char* raw_uri) {
  if (raw_uri == nullptr || *raw_uri == '\0') {
    return std::string();
  }
  g_autoptr(GError) err = nullptr;
  GUri* parsed = g_uri_parse(raw_uri, G_URI_FLAGS_PARSE_RELAXED, &err);
  if (parsed == nullptr) {
    return std::string();
  }
  const char* scheme = g_uri_get_scheme(parsed);
  const char* host = g_uri_get_host(parsed);
  const char* userinfo = g_uri_get_userinfo(parsed);
  int port = g_uri_get_port(parsed);

  std::string result;
  if (scheme != nullptr && host != nullptr && *host != '\0' &&
      (userinfo == nullptr || *userinfo == '\0') &&
      (g_ascii_strcasecmp(scheme, "http") == 0 ||
       g_ascii_strcasecmp(scheme, "https") == 0)) {
    g_autofree gchar* lower_scheme = g_ascii_strdown(scheme, -1);
    g_autofree gchar* lower_host = g_ascii_strdown(host, -1);
    if (port <= 0) {
      port = (g_ascii_strcasecmp(lower_scheme, "https") == 0) ? 443 : 80;
    }
    const bool bracket_ipv6 =
        std::strchr(lower_host, ':') != nullptr && lower_host[0] != '[';
    g_autofree gchar* formatted =
        bracket_ipv6
            ? g_strdup_printf("%s://[%s]:%d", lower_scheme, lower_host, port)
            : g_strdup_printf("%s://%s:%d", lower_scheme, lower_host, port);
    result = formatted != nullptr ? formatted : "";
  }
  g_uri_unref(parsed);
  return result;
}

std::string ExtractPath(const char* raw_uri) {
  if (raw_uri == nullptr || *raw_uri == '\0') {
    return std::string();
  }
  g_autoptr(GError) err = nullptr;
  GUri* parsed = g_uri_parse(raw_uri, G_URI_FLAGS_PARSE_RELAXED, &err);
  if (parsed == nullptr) {
    return std::string();
  }
  const char* path = g_uri_get_path(parsed);
  std::string out = (path != nullptr && *path != '\0') ? path : "/";
  g_uri_unref(parsed);
  return out;
}

bool IsAllowedDocumentNavigation(const char* candidate_raw,
                                 const std::string& target_origin,
                                 const std::string& trusted_origin,
                                 const std::string& trusted_scope_prefix) {
  if (candidate_raw == nullptr || *candidate_raw == '\0') {
    return false;
  }
  if (g_strcmp0(candidate_raw, "about:blank") == 0) {
    return true;
  }
  const std::string candidate_origin = NormalizeOrigin(candidate_raw);
  if (candidate_origin.empty()) {
    return false;
  }
  if (!trusted_origin.empty() || !trusted_scope_prefix.empty()) {
    if (trusted_origin.empty() || trusted_scope_prefix.empty()) {
      return false;
    }
    if (candidate_origin != trusted_origin) {
      return false;
    }
    const std::string candidate_path = ExtractPath(candidate_raw);
    return candidate_path.compare(0, trusted_scope_prefix.size(),
                                  trusted_scope_prefix) == 0;
  }
  if (target_origin.empty()) {
    return false;
  }
  return candidate_origin == target_origin;
}

int ClampDimension(int64_t value, int fallback) {
  if (value <= 0) {
    return fallback;
  }
  if (value < kMinViewDimension) {
    return kMinViewDimension;
  }
  if (value > kMaxViewDimension) {
    return kMaxViewDimension;
  }
  return static_cast<int>(value);
}

int64_t LookupIntArg(FlValue* map, const char* key, int64_t fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr) {
    return fallback;
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    return fl_value_get_int(val);
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_FLOAT) {
    return static_cast<int64_t>(fl_value_get_float(val));
  }
  return fallback;
}

double LookupDoubleArg(FlValue* map, const char* key, double fallback) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return fallback;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr) {
    return fallback;
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_FLOAT) {
    return fl_value_get_float(val);
  }
  if (fl_value_get_type(val) == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(val));
  }
  return fallback;
}

const char* LookupStringArg(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_STRING) {
    return nullptr;
  }
  return fl_value_get_string(val);
}

void ConvertCairoSurfaceToRgba(cairo_surface_t* surface,
                               std::vector<uint8_t>* out_rgba,
                               uint32_t* out_width,
                               uint32_t* out_height) {
  cairo_surface_flush(surface);
  const int width = cairo_image_surface_get_width(surface);
  const int height = cairo_image_surface_get_height(surface);
  if (width <= 0 || height <= 0) {
    return;
  }

  cairo_surface_t* argb_surface = nullptr;
  cairo_surface_t* src = surface;
  if (cairo_surface_get_type(surface) != CAIRO_SURFACE_TYPE_IMAGE ||
      (cairo_image_surface_get_format(surface) != CAIRO_FORMAT_ARGB32 &&
       cairo_image_surface_get_format(surface) != CAIRO_FORMAT_RGB24)) {
    argb_surface =
        cairo_image_surface_create(CAIRO_FORMAT_ARGB32, width, height);
    cairo_t* cr = cairo_create(argb_surface);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_surface(cr, surface, 0.0, 0.0);
    cairo_paint(cr);
    cairo_destroy(cr);
    cairo_surface_flush(argb_surface);
    src = argb_surface;
  }

  const bool has_alpha =
      cairo_image_surface_get_format(src) == CAIRO_FORMAT_ARGB32;
  const unsigned char* data = cairo_image_surface_get_data(src);
  const int stride = cairo_image_surface_get_stride(src);
  if (data != nullptr && stride >= width * 4) {
    out_rgba->resize(static_cast<size_t>(width) * static_cast<size_t>(height) *
                     4u);
    uint8_t* dst = out_rgba->data();
    for (int y = 0; y < height; ++y) {
      const uint32_t* row =
          reinterpret_cast<const uint32_t*>(data + y * stride);
      uint8_t* dst_row = dst + static_cast<size_t>(y) * width * 4u;
      for (int x = 0; x < width; ++x) {
        const uint32_t px = row[x];
        const uint8_t a =
            has_alpha ? static_cast<uint8_t>((px >> 24) & 0xffu) : 0xffu;
        uint8_t r = static_cast<uint8_t>((px >> 16) & 0xffu);
        uint8_t g = static_cast<uint8_t>((px >> 8) & 0xffu);
        uint8_t b = static_cast<uint8_t>(px & 0xffu);
        // Cairo ARGB32 stores premultiplied color channels in native endian
        // 32-bit words; FlPixelBufferTexture uploads unpremultiplied GL_RGBA.
        if (has_alpha) {
          if (a == 0) {
            r = 0;
            g = 0;
            b = 0;
          } else if (a < 255) {
            r = static_cast<uint8_t>(std::min(255, (r * 255 + a / 2) / a));
            g = static_cast<uint8_t>(std::min(255, (g * 255 + a / 2) / a));
            b = static_cast<uint8_t>(std::min(255, (b * 255 + a / 2) / a));
          }
        }
        dst_row[x * 4 + 0] = r;
        dst_row[x * 4 + 1] = g;
        dst_row[x * 4 + 2] = b;
        dst_row[x * 4 + 3] = a;
      }
    }
    *out_width = static_cast<uint32_t>(width);
    *out_height = static_cast<uint32_t>(height);
  }

  if (argb_surface != nullptr) {
    cairo_surface_destroy(argb_surface);
  }
}

}  // namespace

// Custom FlPixelBufferTexture holding thread-safe double-buffered RGBA frames.
G_DECLARE_FINAL_TYPE(SignageWebviewTexture,
                     signage_webview_texture,
                     SIGNAGE,
                     WEBVIEW_TEXTURE,
                     FlPixelBufferTexture)

struct _SignageWebviewTexture {
  FlPixelBufferTexture parent_instance;
  std::mutex* mutex;
  std::vector<uint8_t>* active_rgba;
  std::vector<uint8_t>* render_rgba;
  uint32_t width;
  uint32_t height;
};

G_DEFINE_TYPE(SignageWebviewTexture,
              signage_webview_texture,
              fl_pixel_buffer_texture_get_type())

static gboolean signage_webview_texture_copy_pixels(
    FlPixelBufferTexture* texture,
    const uint8_t** out_buffer,
    uint32_t* width,
    uint32_t* height,
    GError** /*error*/) {
  SignageWebviewTexture* self = SIGNAGE_WEBVIEW_TEXTURE(texture);
  std::lock_guard<std::mutex> lock(*self->mutex);
  if (self->active_rgba->empty() || self->width == 0 || self->height == 0) {
    return FALSE;
  }
  *self->render_rgba = *self->active_rgba;
  *out_buffer = self->render_rgba->data();
  *width = self->width;
  *height = self->height;
  return TRUE;
}

static void signage_webview_texture_finalize(GObject* object) {
  SignageWebviewTexture* self = SIGNAGE_WEBVIEW_TEXTURE(object);
  delete self->active_rgba;
  self->active_rgba = nullptr;
  delete self->render_rgba;
  self->render_rgba = nullptr;
  delete self->mutex;
  self->mutex = nullptr;
  G_OBJECT_CLASS(signage_webview_texture_parent_class)->finalize(object);
}

static void signage_webview_texture_class_init(
    SignageWebviewTextureClass* klass) {
  FL_PIXEL_BUFFER_TEXTURE_CLASS(klass)->copy_pixels =
      signage_webview_texture_copy_pixels;
  G_OBJECT_CLASS(klass)->finalize = signage_webview_texture_finalize;
}

static void signage_webview_texture_init(SignageWebviewTexture* self) {
  self->mutex = new std::mutex();
  self->active_rgba = new std::vector<uint8_t>(4u, 0u);
  self->render_rgba = new std::vector<uint8_t>(4u, 0u);
  self->width = 1;
  self->height = 1;
}

static void signage_webview_texture_update_frame(SignageWebviewTexture* self,
                                                 std::vector<uint8_t>&& rgba,
                                                 uint32_t width,
                                                 uint32_t height) {
  if (self == nullptr || rgba.empty() || width == 0 || height == 0) {
    return;
  }
  std::lock_guard<std::mutex> lock(*self->mutex);
  *self->active_rgba = std::move(rgba);
  self->width = width;
  self->height = height;
}

namespace {

struct LinuxWebViewInstance;

}  // namespace

struct _SignageWebviewManager {
  GObject parent_instance;
  FlTextureRegistrar* texture_registrar;
  FlMethodChannel* channel;
  int64_t next_view_id;
  std::unordered_map<int64_t, std::shared_ptr<LinuxWebViewInstance>>* views;
};

G_DEFINE_TYPE(SignageWebviewManager, signage_webview_manager, G_TYPE_OBJECT)

namespace {

struct LinuxWebViewInstance
    : public std::enable_shared_from_this<LinuxWebViewInstance> {
  int64_t view_id = 0;
  SignageWebviewManager* manager = nullptr;
  SignageWebviewTexture* texture = nullptr;
  int64_t texture_id = -1;

  GtkWidget* offscreen_window = nullptr;
  WebKitWebsiteDataManager* data_manager = nullptr;
  WebKitWebContext* web_context = nullptr;
  WebKitUserContentManager* content_manager = nullptr;
  WebKitWebView* web_view = nullptr;
  GCancellable* cancellable = nullptr;

  int logical_width = 800;
  int logical_height = 600;
  guint pressed_buttons_mask = 0;
  guint snapshot_timer_id = 0;
  bool snapshot_in_flight = false;
  bool disposed = false;

  std::string target_origin;
  std::string trusted_origin;
  std::string trusted_scope_prefix;
  bool allow_html_load = false;
  std::unordered_set<std::string> allowed_html_urls;

  void EmitEvent(const char* method, FlValue* extra_fields) {
    if (disposed || manager == nullptr || manager->channel == nullptr) {
      if (extra_fields != nullptr) {
        fl_value_unref(extra_fields);
      }
      return;
    }
    g_autoptr(FlValue) args =
        extra_fields != nullptr ? extra_fields : fl_value_new_map();
    fl_value_set_string_take(args, "viewId", fl_value_new_int(view_id));
    fl_method_channel_invoke_method(manager->channel, method, args, nullptr,
                                    nullptr, nullptr);
  }

  void RequestSnapshot();
  void Destroy();
};

void OnSnapshotReady(GObject* source_object,
                     GAsyncResult* res,
                     gpointer user_data) {
  std::unique_ptr<std::weak_ptr<LinuxWebViewInstance>> weak_holder(
      static_cast<std::weak_ptr<LinuxWebViewInstance>*>(user_data));
  g_autoptr(GError) error = nullptr;
  cairo_surface_t* surface = webkit_web_view_get_snapshot_finish(
      WEBKIT_WEB_VIEW(source_object), res, &error);

  std::shared_ptr<LinuxWebViewInstance> inst = weak_holder->lock();
  if (!inst) {
    if (surface != nullptr) {
      cairo_surface_destroy(surface);
    }
    return;
  }
  inst->snapshot_in_flight = false;
  if (inst->disposed || surface == nullptr) {
    if (surface != nullptr) {
      cairo_surface_destroy(surface);
    }
    return;
  }

  std::vector<uint8_t> rgba;
  uint32_t width = 0;
  uint32_t height = 0;
  ConvertCairoSurfaceToRgba(surface, &rgba, &width, &height);
  cairo_surface_destroy(surface);

  if (!rgba.empty() && width > 0 && height > 0 && inst->texture != nullptr &&
      inst->manager != nullptr && inst->manager->texture_registrar != nullptr) {
    signage_webview_texture_update_frame(inst->texture, std::move(rgba), width,
                                         height);
    fl_texture_registrar_mark_texture_frame_available(
        inst->manager->texture_registrar, FL_TEXTURE(inst->texture));
  }
}

void LinuxWebViewInstance::RequestSnapshot() {
  if (disposed || snapshot_in_flight || web_view == nullptr ||
      !gtk_widget_get_realized(GTK_WIDGET(web_view))) {
    return;
  }
  snapshot_in_flight = true;
  auto* weak_ref = new std::weak_ptr<LinuxWebViewInstance>(shared_from_this());
  webkit_web_view_get_snapshot(
      web_view, WEBKIT_SNAPSHOT_REGION_VISIBLE,
      WEBKIT_SNAPSHOT_OPTIONS_TRANSPARENT_BACKGROUND, cancellable,
      OnSnapshotReady, weak_ref);
}

gboolean OnSnapshotTimerTick(gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst == nullptr || inst->disposed) {
    return G_SOURCE_REMOVE;
  }
  inst->RequestSnapshot();
  return G_SOURCE_CONTINUE;
}

gboolean OnOffscreenDamageEvent(GtkWidget* /*widget*/,
                                GdkEventExpose* /*event*/,
                                gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst != nullptr && !inst->disposed) {
    inst->RequestSnapshot();
  }
  return FALSE;
}

void OnDownloadStarted(WebKitWebContext* /*context*/,
                       WebKitDownload* download,
                       gpointer /*user_data*/) {
  if (download != nullptr) {
    webkit_download_cancel(download);
  }
}

gboolean OnDecidePolicy(WebKitWebView* /*web_view*/,
                        WebKitPolicyDecision* decision,
                        WebKitPolicyDecisionType decision_type,
                        gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst == nullptr || inst->disposed) {
    webkit_policy_decision_ignore(decision);
    return TRUE;
  }

  switch (decision_type) {
    case WEBKIT_POLICY_DECISION_TYPE_NEW_WINDOW_ACTION: {
      // Fail-closed: block all window.open() and target="_blank" popups.
      webkit_policy_decision_ignore(decision);
      return TRUE;
    }
    case WEBKIT_POLICY_DECISION_TYPE_NAVIGATION_ACTION: {
      WebKitNavigationPolicyDecision* nav_decision =
          WEBKIT_NAVIGATION_POLICY_DECISION(decision);
      WebKitNavigationAction* action =
          webkit_navigation_policy_decision_get_navigation_action(nav_decision);
      const char* frame_name =
          action != nullptr ? webkit_navigation_action_get_frame_name(action)
                            : nullptr;
      if (frame_name != nullptr && g_strcmp0(frame_name, "_blank") == 0) {
        webkit_policy_decision_ignore(decision);
        return TRUE;
      }
      WebKitURIRequest* request =
          action != nullptr ? webkit_navigation_action_get_request(action)
                            : nullptr;
      const char* uri =
          request != nullptr ? webkit_uri_request_get_uri(request) : nullptr;

      bool allowed = false;
      if (uri != nullptr && inst->allow_html_load &&
          inst->allowed_html_urls.count(uri) > 0) {
        allowed = true;
      } else {
        allowed = IsAllowedDocumentNavigation(uri, inst->target_origin,
                                              inst->trusted_origin,
                                              inst->trusted_scope_prefix);
      }

      FlValue* ev = fl_value_new_map();
      fl_value_set_string_take(
          ev, "url", fl_value_new_string(uri != nullptr ? uri : ""));
      fl_value_set_string_take(ev, "allowed", fl_value_new_bool(allowed));
      inst->EmitEvent("onNavigationDecision", ev);

      if (allowed) {
        webkit_policy_decision_use(decision);
      } else {
        webkit_policy_decision_ignore(decision);
      }
      return TRUE;
    }
    case WEBKIT_POLICY_DECISION_TYPE_RESPONSE: {
      WebKitResponsePolicyDecision* resp_decision =
          WEBKIT_RESPONSE_POLICY_DECISION(decision);
      if (webkit_response_policy_decision_is_mime_type_supported(
              resp_decision)) {
        webkit_policy_decision_use(decision);
      } else {
        webkit_policy_decision_ignore(decision);
      }
      return TRUE;
    }
    default:
      webkit_policy_decision_ignore(decision);
      return TRUE;
  }
}

GtkWidget* OnCreatePopupWindow(WebKitWebView* /*web_view*/,
                               WebKitNavigationAction* /*navigation_action*/,
                               gpointer /*user_data*/) {
  // Returning nullptr denies creation of any secondary popup WebKitWebView.
  return nullptr;
}

gboolean OnPermissionRequest(WebKitWebView* /*web_view*/,
                             WebKitPermissionRequest* request,
                             gpointer /*user_data*/) {
  if (request != nullptr) {
    webkit_permission_request_deny(request);
  }
  return TRUE;
}

gboolean OnAuthenticate(WebKitWebView* /*web_view*/,
                        WebKitAuthenticationRequest* request,
                        gpointer /*user_data*/) {
  if (request != nullptr) {
    webkit_authentication_request_cancel(request);
  }
  return TRUE;
}

gboolean OnScriptDialog(WebKitWebView* /*web_view*/,
                        WebKitScriptDialog* dialog,
                        gpointer /*user_data*/) {
  if (dialog != nullptr) {
    const WebKitScriptDialogType dtype =
        webkit_script_dialog_get_dialog_type(dialog);
    if (dtype == WEBKIT_SCRIPT_DIALOG_CONFIRM ||
        dtype == WEBKIT_SCRIPT_DIALOG_BEFORE_UNLOAD_CONFIRM) {
      webkit_script_dialog_confirm_set_confirmed(dialog, FALSE);
    } else if (dtype == WEBKIT_SCRIPT_DIALOG_PROMPT) {
      webkit_script_dialog_prompt_set_text(dialog, nullptr);
    }
  }
  return TRUE;
}

gboolean OnPrintRequested(WebKitWebView* /*web_view*/,
                          WebKitPrintOperation* /*print_operation*/,
                          gpointer /*user_data*/) {
  return TRUE;
}

gboolean OnContextMenu(WebKitWebView* /*web_view*/,
                       WebKitContextMenu* /*context_menu*/,
                       GdkEvent* /*event*/,
                       WebKitHitTestResult* /*hit_test_result*/,
                       gpointer /*user_data*/) {
  return TRUE;
}

gboolean OnEnterFullscreen(WebKitWebView* /*web_view*/, gpointer /*user_data*/) {
  return TRUE;
}

gboolean OnLoadFailedWithTlsErrors(WebKitWebView* /*web_view*/,
                                   gchar* failing_uri,
                                   GTlsCertificate* /*certificate*/,
                                   GTlsCertificateFlags errors,
                                   gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst != nullptr && !inst->disposed) {
    g_autofree gchar* msg = g_strdup_printf(
        "WebView TLS error (0x%x): certificate verification failed for %s",
        static_cast<unsigned int>(errors),
        failing_uri != nullptr ? failing_uri : "");
    FlValue* ev = fl_value_new_map();
    fl_value_set_string_take(ev, "code",
                             fl_value_new_int(static_cast<int64_t>(errors)));
    fl_value_set_string_take(ev, "description", fl_value_new_string(msg));
    fl_value_set_string_take(
        ev, "url",
        fl_value_new_string(failing_uri != nullptr ? failing_uri : ""));
    fl_value_set_string_take(ev, "isTlsError", fl_value_new_bool(true));
    inst->EmitEvent("onWebError", ev);
  }
  // Returning TRUE suppresses WebKit's stock error page and aborts the load
  // fail-closed without trusting or whitelisting the certificate.
  return TRUE;
}

gboolean OnLoadFailed(WebKitWebView* /*web_view*/,
                      WebKitLoadEvent /*load_event*/,
                      gchar* failing_uri,
                      GError* error,
                      gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst != nullptr && !inst->disposed) {
    const int code = error != nullptr ? error->code : -1;
    const char* err_msg =
        (error != nullptr && error->message != nullptr) ? error->message
                                                        : "Load failed";
    g_autofree gchar* formatted =
        g_strdup_printf("WebView error (%d): %s", code, err_msg);
    FlValue* ev = fl_value_new_map();
    fl_value_set_string_take(ev, "code", fl_value_new_int(code));
    fl_value_set_string_take(ev, "description", fl_value_new_string(formatted));
    fl_value_set_string_take(
        ev, "url",
        fl_value_new_string(failing_uri != nullptr ? failing_uri : ""));
    fl_value_set_string_take(ev, "isTlsError", fl_value_new_bool(false));
    inst->EmitEvent("onWebError", ev);
  }
  return TRUE;
}

void OnWebProcessTerminated(WebKitWebView* /*web_view*/,
                            WebKitWebProcessTerminationReason reason,
                            gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst == nullptr || inst->disposed ||
      reason == WEBKIT_WEB_PROCESS_TERMINATED_BY_API) {
    return;
  }
  FlValue* ev = fl_value_new_map();
  fl_value_set_string_take(ev, "code",
                           fl_value_new_int(static_cast<int64_t>(reason)));
  fl_value_set_string_take(
      ev, "description",
      fl_value_new_string("WebView error: WebKit web process terminated"));
  fl_value_set_string_take(ev, "url", fl_value_new_string(""));
  fl_value_set_string_take(ev, "isTlsError", fl_value_new_bool(false));
  inst->EmitEvent("onWebError", ev);
}

void OnEvaluateBridgeShimFinished(GObject* object,
                                  GAsyncResult* result,
                                  gpointer /*user_data*/) {
  g_autoptr(GError) error = nullptr;
  JSCValue* val = webkit_web_view_evaluate_javascript_finish(
      WEBKIT_WEB_VIEW(object), result, &error);
  if (val != nullptr) {
    g_object_unref(val);
  }
}

void OnLoadChanged(WebKitWebView* web_view,
                   WebKitLoadEvent load_event,
                   gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (inst == nullptr || inst->disposed) {
    return;
  }
  const char* current_uri = webkit_web_view_get_uri(web_view);
  const char* safe_uri = current_uri != nullptr ? current_uri : "";

  if (load_event == WEBKIT_LOAD_STARTED ||
      load_event == WEBKIT_LOAD_REDIRECTED) {
    FlValue* ev = fl_value_new_map();
    fl_value_set_string_take(ev, "url", fl_value_new_string(safe_uri));
    inst->EmitEvent("onPageStarted", ev);
  } else if (load_event == WEBKIT_LOAD_COMMITTED) {
    if (!inst->trusted_origin.empty()) {
      webkit_web_view_evaluate_javascript(web_view, kBridgeShimJs, -1, nullptr,
                                          nullptr, inst->cancellable,
                                          OnEvaluateBridgeShimFinished, nullptr);
    }
    inst->RequestSnapshot();
  } else if (load_event == WEBKIT_LOAD_FINISHED) {
    if (!inst->trusted_origin.empty()) {
      webkit_web_view_evaluate_javascript(web_view, kBridgeShimJs, -1, nullptr,
                                          nullptr, inst->cancellable,
                                          OnEvaluateBridgeShimFinished, nullptr);
    }
    FlValue* ev = fl_value_new_map();
    fl_value_set_string_take(ev, "url", fl_value_new_string(safe_uri));
    inst->EmitEvent("onPageFinished", ev);
    inst->RequestSnapshot();
  }
}

gboolean OnScriptMessageWithReplyReceived(
    WebKitUserContentManager* /*manager*/,
    JSCValue* value,
    WebKitScriptMessageReply* reply,
    gpointer user_data) {
  auto* inst = static_cast<LinuxWebViewInstance*>(user_data);
  if (value != nullptr && reply != nullptr) {
    JSCContext* ctx = jsc_value_get_context(value);
    if (ctx != nullptr) {
      JSCValue* undef = jsc_value_new_undefined(ctx);
      webkit_script_message_reply_return_value(reply, undef);
      g_object_unref(undef);
    }
  }
  if (inst == nullptr || inst->disposed || value == nullptr ||
      inst->trusted_origin.empty()) {
    return TRUE;
  }
  g_autofree gchar* raw = nullptr;
  if (jsc_value_is_string(value)) {
    raw = jsc_value_to_string(value);
  } else {
    raw = jsc_value_to_json(value, 0);
  }
  if (raw != nullptr && std::strlen(raw) <= 64 * 1024) {
    FlValue* ev = fl_value_new_map();
    fl_value_set_string_take(ev, "message", fl_value_new_string(raw));
    inst->EmitEvent("onBridgeMessage", ev);
  }
  return TRUE;
}

void LinuxWebViewInstance::Destroy() {
  if (disposed) {
    return;
  }
  disposed = true;
  if (snapshot_timer_id != 0) {
    g_source_remove(snapshot_timer_id);
    snapshot_timer_id = 0;
  }
  if (cancellable != nullptr) {
    g_cancellable_cancel(cancellable);
  }
  if (content_manager != nullptr) {
    g_signal_handlers_disconnect_by_data(content_manager, this);
    webkit_user_content_manager_remove_all_scripts(content_manager);
  }
  if (web_context != nullptr) {
    g_signal_handlers_disconnect_by_data(web_context, this);
  }
  if (web_view != nullptr) {
    g_signal_handlers_disconnect_by_data(web_view, this);
    webkit_web_view_stop_loading(web_view);
    webkit_web_view_terminate_web_process(web_view);
  }
  if (offscreen_window != nullptr) {
    g_signal_handlers_disconnect_by_data(offscreen_window, this);
    gtk_widget_destroy(offscreen_window);
    offscreen_window = nullptr;
    web_view = nullptr;
  }
  if (texture != nullptr && manager != nullptr &&
      manager->texture_registrar != nullptr) {
    fl_texture_registrar_unregister_texture(manager->texture_registrar,
                                            FL_TEXTURE(texture));
  }
  g_clear_object(&texture);
  g_clear_object(&content_manager);
  g_clear_object(&web_context);
  g_clear_object(&data_manager);
  g_clear_object(&cancellable);
}

guint ButtonToModifierMask(guint button) {
  switch (button) {
    case 1:
      return GDK_BUTTON1_MASK;
    case 2:
      return GDK_BUTTON2_MASK;
    case 3:
      return GDK_BUTTON3_MASK;
    default:
      return 0;
  }
}

GdkDevice* GetDefaultPointerDevice(GtkWidget* widget) {
  GdkDisplay* display =
      widget != nullptr ? gtk_widget_get_display(widget) : gdk_display_get_default();
  if (display == nullptr) {
    return nullptr;
  }
  GdkSeat* seat = gdk_display_get_default_seat(display);
  return seat != nullptr ? gdk_seat_get_pointer(seat) : nullptr;
}

void DispatchPointerToWebView(LinuxWebViewInstance* inst, FlValue* args) {
  if (inst == nullptr || inst->disposed || inst->web_view == nullptr) {
    return;
  }
  GtkWidget* widget = GTK_WIDGET(inst->web_view);
  if (!gtk_widget_get_realized(widget)) {
    return;
  }
  GdkWindow* window = gtk_widget_get_window(widget);
  if (window == nullptr) {
    return;
  }

  const char* kind = LookupStringArg(args, "kind");
  if (kind == nullptr) {
    return;
  }
  const double x = std::max(
      0.0, std::min(static_cast<double>(inst->logical_width),
                    LookupDoubleArg(args, "x", 0.0)));
  const double y = std::max(
      0.0, std::min(static_cast<double>(inst->logical_height),
                    LookupDoubleArg(args, "y", 0.0)));
  const guint32 ev_time = static_cast<guint32>(g_get_monotonic_time() / 1000);
  GdkDevice* pointer = GetDefaultPointerDevice(widget);

  if (g_strcmp0(kind, "down") == 0 || g_strcmp0(kind, "up") == 0) {
    const bool is_down = g_strcmp0(kind, "down") == 0;
    const int64_t raw_btn = LookupIntArg(args, "button", 1);
    const guint button =
        raw_btn == 2 ? 3u : (raw_btn == 4 ? 2u : 1u);  // Flutter primary/sec/mid.
    const guint btn_mask = ButtonToModifierMask(button);

    GdkEvent* event =
        gdk_event_new(is_down ? GDK_BUTTON_PRESS : GDK_BUTTON_RELEASE);
    event->button.window = GDK_WINDOW(g_object_ref(window));
    event->button.send_event = TRUE;
    event->button.time = ev_time;
    event->button.x = x;
    event->button.y = y;
    event->button.x_root = x;
    event->button.y_root = y;
    event->button.state = inst->pressed_buttons_mask;
    event->button.button = button;
    if (pointer != nullptr) {
      gdk_event_set_device(event, pointer);
    }

    if (is_down) {
      inst->pressed_buttons_mask |= btn_mask;
      gtk_widget_grab_focus(widget);
    } else {
      inst->pressed_buttons_mask &= ~btn_mask;
    }

    gtk_widget_event(widget, event);
    gdk_event_free(event);
    inst->RequestSnapshot();
  } else if (g_strcmp0(kind, "move") == 0 || g_strcmp0(kind, "hover") == 0) {
    GdkEvent* event = gdk_event_new(GDK_MOTION_NOTIFY);
    event->motion.window = GDK_WINDOW(g_object_ref(window));
    event->motion.send_event = TRUE;
    event->motion.time = ev_time;
    event->motion.x = x;
    event->motion.y = y;
    event->motion.x_root = x;
    event->motion.y_root = y;
    event->motion.state = inst->pressed_buttons_mask;
    event->motion.is_hint = FALSE;
    if (pointer != nullptr) {
      gdk_event_set_device(event, pointer);
    }

    gtk_widget_event(widget, event);
    gdk_event_free(event);
    inst->RequestSnapshot();
  } else if (g_strcmp0(kind, "scroll") == 0) {
    const double dx = LookupDoubleArg(args, "deltaX", 0.0);
    const double dy = LookupDoubleArg(args, "deltaY", 0.0);
    GdkEvent* event = gdk_event_new(GDK_SCROLL);
    event->scroll.window = GDK_WINDOW(g_object_ref(window));
    event->scroll.send_event = TRUE;
    event->scroll.time = ev_time;
    event->scroll.x = x;
    event->scroll.y = y;
    event->scroll.x_root = x;
    event->scroll.y_root = y;
    event->scroll.state = inst->pressed_buttons_mask;
    event->scroll.direction = GDK_SCROLL_SMOOTH;
    event->scroll.delta_x = dx / 40.0;
    event->scroll.delta_y = dy / 40.0;
    if (pointer != nullptr) {
      gdk_event_set_device(event, pointer);
    }

    gtk_widget_event(widget, event);
    gdk_event_free(event);
    inst->RequestSnapshot();
  }
}

struct AsyncMethodCallContext {
  FlMethodCall* method_call = nullptr;
  std::weak_ptr<LinuxWebViewInstance> weak_instance;

  explicit AsyncMethodCallContext(
      FlMethodCall* call,
      const std::shared_ptr<LinuxWebViewInstance>& inst)
      : method_call(FL_METHOD_CALL(g_object_ref(call))), weak_instance(inst) {}

  ~AsyncMethodCallContext() {
    if (method_call != nullptr) {
      g_object_unref(method_call);
    }
  }
};

void OnEvaluateJsCallFinished(GObject* object,
                              GAsyncResult* result,
                              gpointer user_data) {
  std::unique_ptr<AsyncMethodCallContext> ctx(
      static_cast<AsyncMethodCallContext*>(user_data));
  g_autoptr(GError) error = nullptr;
  JSCValue* val = webkit_web_view_evaluate_javascript_finish(
      WEBKIT_WEB_VIEW(object), result, &error);
  if (val != nullptr) {
    g_object_unref(val);
  }
  if (auto inst = ctx->weak_instance.lock()) {
    inst->RequestSnapshot();
  }
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
      fl_method_success_response_new(fl_value_new_bool(error == nullptr)));
  fl_method_call_respond(ctx->method_call, response, nullptr);
}

void OnClearWebsiteDataFinished(GObject* object,
                                GAsyncResult* result,
                                gpointer user_data) {
  std::unique_ptr<AsyncMethodCallContext> ctx(
      static_cast<AsyncMethodCallContext*>(user_data));
  g_autoptr(GError) error = nullptr;
  const gboolean ok = webkit_website_data_manager_clear_finish(
      WEBKIT_WEBSITE_DATA_MANAGER(object), result, &error);
  g_autoptr(FlMethodResponse) response = FL_METHOD_RESPONSE(
      fl_method_success_response_new(fl_value_new_bool(ok == TRUE)));
  fl_method_call_respond(ctx->method_call, response, nullptr);
}

std::shared_ptr<LinuxWebViewInstance> CreateWebViewInstance(
    SignageWebviewManager* self,
    int width,
    int height) {
  auto inst = std::make_shared<LinuxWebViewInstance>();
  inst->view_id = ++self->next_view_id;
  inst->manager = self;
  inst->logical_width = width;
  inst->logical_height = height;
  inst->cancellable = g_cancellable_new();

  // Register dedicated RGBA pixel-buffer texture in Flutter's Linux engine.
  inst->texture = SIGNAGE_WEBVIEW_TEXTURE(
      g_object_new(signage_webview_texture_get_type(), nullptr));
  if (!fl_texture_registrar_register_texture(self->texture_registrar,
                                             FL_TEXTURE(inst->texture))) {
    inst->Destroy();
    return nullptr;
  }
  inst->texture_id = fl_texture_get_id(FL_TEXTURE(inst->texture));

  // Strictly isolated ephemeral per-view session & website data manager:
  // cookies, cache, IndexedDB, and storage never touch disk or cross views,
  // and TLS certificate errors fail closed.
  inst->data_manager = webkit_website_data_manager_new_ephemeral();
  webkit_website_data_manager_set_tls_errors_policy(
      inst->data_manager, WEBKIT_TLS_ERRORS_POLICY_FAIL);

  inst->web_context =
      webkit_web_context_new_with_website_data_manager(inst->data_manager);
  webkit_web_context_set_cache_model(inst->web_context,
                                     WEBKIT_CACHE_MODEL_DOCUMENT_VIEWER);
  g_signal_connect(inst->web_context, "download-started",
                   G_CALLBACK(OnDownloadStarted), inst.get());

  // Per-view UserContentManager with top-frame-only bridge shim and reply handler.
  inst->content_manager = webkit_user_content_manager_new();
  g_autofree gchar* signal_detail =
      g_strdup_printf("script-message-with-reply-received::%s", kBridgeHandlerName);
  g_signal_connect(inst->content_manager, signal_detail,
                   G_CALLBACK(OnScriptMessageWithReplyReceived), inst.get());
  webkit_user_content_manager_register_script_message_handler_with_reply(
      inst->content_manager, kBridgeHandlerName, nullptr);

  WebKitUserScript* bridge_script = webkit_user_script_new(
      kBridgeShimJs, WEBKIT_USER_CONTENT_INJECT_TOP_FRAME,
      WEBKIT_USER_SCRIPT_INJECT_AT_DOCUMENT_START, nullptr, nullptr);
  webkit_user_content_manager_add_script(inst->content_manager, bridge_script);
  webkit_user_script_unref(bridge_script);

  // Hardened kiosk WebKitSettings matching Windows WebView2 zero-trust posture.
  g_autoptr(WebKitSettings) settings = webkit_settings_new();
  webkit_settings_set_enable_javascript(settings, TRUE);
  webkit_settings_set_javascript_can_open_windows_automatically(settings,
                                                                FALSE);
  webkit_settings_set_allow_modal_dialogs(settings, FALSE);
  webkit_settings_set_allow_file_access_from_file_urls(settings, FALSE);
  webkit_settings_set_allow_universal_access_from_file_urls(settings, FALSE);
  webkit_settings_set_enable_developer_extras(settings, FALSE);
  webkit_settings_set_enable_page_cache(settings, FALSE);
  webkit_settings_set_enable_back_forward_navigation_gestures(settings, FALSE);
  // Software compositing inside GtkOffscreenWindow avoids EGL/DMABUF blank
  // frames on X11/Wayland and guarantees reliable Cairo offscreen snapshots.
  webkit_settings_set_hardware_acceleration_policy(
      settings, WEBKIT_HARDWARE_ACCELERATION_POLICY_NEVER);

  inst->web_view = WEBKIT_WEB_VIEW(g_object_new(
      WEBKIT_TYPE_WEB_VIEW, "web-context", inst->web_context,
      "user-content-manager", inst->content_manager, "settings", settings,
      nullptr));

  GdkRGBA bg = {0.039, 0.067, 0.122, 1.0};  // #0A111F signage dark surface.
  webkit_web_view_set_background_color(inst->web_view, &bg);
  webkit_web_view_set_zoom_level(inst->web_view, 1.0);

  g_signal_connect(inst->web_view, "decide-policy", G_CALLBACK(OnDecidePolicy),
                   inst.get());
  g_signal_connect(inst->web_view, "create", G_CALLBACK(OnCreatePopupWindow),
                   inst.get());
  g_signal_connect(inst->web_view, "permission-request",
                   G_CALLBACK(OnPermissionRequest), inst.get());
  g_signal_connect(inst->web_view, "authenticate", G_CALLBACK(OnAuthenticate),
                   inst.get());
  g_signal_connect(inst->web_view, "script-dialog", G_CALLBACK(OnScriptDialog),
                   inst.get());
  g_signal_connect(inst->web_view, "print", G_CALLBACK(OnPrintRequested),
                   inst.get());
  g_signal_connect(inst->web_view, "context-menu", G_CALLBACK(OnContextMenu),
                   inst.get());
  g_signal_connect(inst->web_view, "enter-fullscreen",
                   G_CALLBACK(OnEnterFullscreen), inst.get());
  g_signal_connect(inst->web_view, "load-failed-with-tls-errors",
                   G_CALLBACK(OnLoadFailedWithTlsErrors), inst.get());
  g_signal_connect(inst->web_view, "load-failed", G_CALLBACK(OnLoadFailed),
                   inst.get());
  g_signal_connect(inst->web_view, "web-process-terminated",
                   G_CALLBACK(OnWebProcessTerminated), inst.get());
  g_signal_connect(inst->web_view, "load-changed", G_CALLBACK(OnLoadChanged),
                   inst.get());

  // Host inside a realized hidden GtkOffscreenWindow so GDK allocates a valid
  // offscreen backing surface without overlapping Flutter's z-ordered canvas.
  inst->offscreen_window = gtk_offscreen_window_new();
  GdkScreen* screen = gtk_widget_get_screen(inst->offscreen_window);
  if (screen != nullptr) {
    GdkVisual* visual = gdk_screen_get_rgba_visual(screen);
    if (visual != nullptr) {
      gtk_widget_set_visual(inst->offscreen_window, visual);
    }
  }
  gtk_widget_set_app_paintable(inst->offscreen_window, TRUE);
  gtk_window_set_default_size(GTK_WINDOW(inst->offscreen_window), width,
                              height);
  gtk_widget_set_size_request(GTK_WIDGET(inst->web_view), width, height);
  gtk_container_add(GTK_CONTAINER(inst->offscreen_window),
                    GTK_WIDGET(inst->web_view));
  g_signal_connect(inst->offscreen_window, "damage-event",
                   G_CALLBACK(OnOffscreenDamageEvent), inst.get());
  gtk_widget_show_all(inst->offscreen_window);

  fl_texture_registrar_mark_texture_frame_available(
      self->texture_registrar, FL_TEXTURE(inst->texture));
  inst->snapshot_timer_id =
      g_timeout_add(kSnapshotIntervalMs, OnSnapshotTimerTick, inst.get());
  return inst;
}

void HandleMethodCall(FlMethodChannel* /*channel*/,
                      FlMethodCall* method_call,
                      gpointer user_data) {
  SignageWebviewManager* self = SIGNAGE_WEBVIEW_MANAGER(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);

  if (g_strcmp0(method, "create") == 0) {
    const int width = ClampDimension(LookupIntArg(args, "width", 800), 800);
    const int height = ClampDimension(LookupIntArg(args, "height", 600), 600);
    auto inst = CreateWebViewInstance(self, width, height);
    if (!inst) {
      g_autoptr(FlMethodResponse) err = FL_METHOD_RESPONSE(
          fl_method_error_response_new("WEBVIEW_CREATE_FAILED",
                                       "Failed to initialize WebKitGTK texture",
                                       nullptr));
      fl_method_call_respond(method_call, err, nullptr);
      return;
    }
    (*self->views)[inst->view_id] = inst;
    g_autoptr(FlValue) result = fl_value_new_map();
    fl_value_set_string_take(result, "viewId", fl_value_new_int(inst->view_id));
    fl_value_set_string_take(result, "textureId",
                             fl_value_new_int(inst->texture_id));
    g_autoptr(FlMethodResponse) resp =
        FL_METHOD_RESPONSE(fl_method_success_response_new(result));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  const int64_t view_id = LookupIntArg(args, "viewId", -1);
  auto it = self->views->find(view_id);
  if (it == self->views->end()) {
    if (g_strcmp0(method, "dispose") == 0) {
      g_autoptr(FlMethodResponse) ok = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(true)));
      fl_method_call_respond(method_call, ok, nullptr);
      return;
    }
    g_autoptr(FlMethodResponse) err = FL_METHOD_RESPONSE(
        fl_method_error_response_new("WEBVIEW_NOT_FOUND",
                                     "Linux WebView instance not found",
                                     nullptr));
    fl_method_call_respond(method_call, err, nullptr);
    return;
  }
  std::shared_ptr<LinuxWebViewInstance> inst = it->second;

  if (g_strcmp0(method, "dispose") == 0) {
    self->views->erase(it);
    inst->Destroy();
    g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(true)));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  if (g_strcmp0(method, "resize") == 0) {
    const int width =
        ClampDimension(LookupIntArg(args, "width", inst->logical_width),
                       inst->logical_width);
    const int height =
        ClampDimension(LookupIntArg(args, "height", inst->logical_height),
                       inst->logical_height);
    if (width != inst->logical_width || height != inst->logical_height) {
      inst->logical_width = width;
      inst->logical_height = height;
      if (inst->web_view != nullptr) {
        gtk_widget_set_size_request(GTK_WIDGET(inst->web_view), width, height);
      }
      if (inst->offscreen_window != nullptr) {
        gtk_window_resize(GTK_WINDOW(inst->offscreen_window), width, height);
        gtk_widget_queue_resize(inst->offscreen_window);
      }
      inst->RequestSnapshot();
    }
    g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(true)));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  if (g_strcmp0(method, "loadUrl") == 0) {
    const char* raw_url = LookupStringArg(args, "url");
    const char* trusted_scope = LookupStringArg(args, "trustedScopePrefix");
    inst->allow_html_load = false;
    inst->allowed_html_urls.clear();
    inst->target_origin.clear();
    inst->trusted_origin.clear();
    inst->trusted_scope_prefix.clear();

    const char* target_to_load = "about:blank";
    if (raw_url != nullptr && g_strcmp0(raw_url, "about:blank") != 0) {
      const std::string origin = NormalizeOrigin(raw_url);
      if (!origin.empty()) {
        inst->target_origin = origin;
        if (trusted_scope != nullptr && *trusted_scope != '\0') {
          inst->trusted_origin = origin;
          inst->trusted_scope_prefix = trusted_scope;
        }
        if (IsAllowedDocumentNavigation(raw_url, inst->target_origin,
                                        inst->trusted_origin,
                                        inst->trusted_scope_prefix)) {
          target_to_load = raw_url;
        } else {
          inst->target_origin.clear();
          inst->trusted_origin.clear();
          inst->trusted_scope_prefix.clear();
        }
      }
    }
    webkit_web_view_load_uri(inst->web_view, target_to_load);
    g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(true)));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  if (g_strcmp0(method, "loadHtml") == 0) {
    const char* html = LookupStringArg(args, "html");
    const char* base_url = LookupStringArg(args, "baseUrl");
    inst->target_origin.clear();
    inst->trusted_origin.clear();
    inst->trusted_scope_prefix.clear();
    inst->allow_html_load = true;
    inst->allowed_html_urls = {"about:blank", "about:srcdoc"};
    if (base_url != nullptr && *base_url != '\0') {
      inst->allowed_html_urls.insert(base_url);
    }
    webkit_web_view_load_html(
        inst->web_view, html != nullptr ? html : "",
        (base_url != nullptr && *base_url != '\0') ? base_url : nullptr);
    g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(true)));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  if (g_strcmp0(method, "evaluateJavascript") == 0) {
    const char* source = LookupStringArg(args, "source");
    if (source == nullptr || inst->web_view == nullptr) {
      g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
          fl_method_success_response_new(fl_value_new_bool(false)));
      fl_method_call_respond(method_call, resp, nullptr);
      return;
    }
    auto* call_ctx = new AsyncMethodCallContext(method_call, inst);
    webkit_web_view_evaluate_javascript(
        inst->web_view, source, -1, nullptr, nullptr, inst->cancellable,
        OnEvaluateJsCallFinished, call_ctx);
    return;
  }

  if (g_strcmp0(method, "scrollTo") == 0) {
    const int64_t x = LookupIntArg(args, "x", 0);
    const int64_t y = LookupIntArg(args, "y", 0);
    g_autofree gchar* js = g_strdup_printf(
        "try{window.scrollTo(%lld,%lld);}catch(_){}",
        static_cast<long long>(x), static_cast<long long>(y));
    auto* call_ctx = new AsyncMethodCallContext(method_call, inst);
    webkit_web_view_evaluate_javascript(inst->web_view, js, -1, nullptr,
                                        nullptr, inst->cancellable,
                                        OnEvaluateJsCallFinished, call_ctx);
    return;
  }

  if (g_strcmp0(method, "clearData") == 0) {
    const char* kind = LookupStringArg(args, "kind");
    WebKitWebsiteDataTypes types = WEBKIT_WEBSITE_DATA_ALL;
    if (kind != nullptr) {
      if (g_strcmp0(kind, "cache") == 0) {
        types = static_cast<WebKitWebsiteDataTypes>(
            WEBKIT_WEBSITE_DATA_MEMORY_CACHE | WEBKIT_WEBSITE_DATA_DISK_CACHE |
            WEBKIT_WEBSITE_DATA_OFFLINE_APPLICATION_CACHE);
      } else if (g_strcmp0(kind, "localStorage") == 0) {
        types = static_cast<WebKitWebsiteDataTypes>(
            WEBKIT_WEBSITE_DATA_LOCAL_STORAGE |
            WEBKIT_WEBSITE_DATA_SESSION_STORAGE |
            WEBKIT_WEBSITE_DATA_INDEXEDDB_DATABASES);
      } else if (g_strcmp0(kind, "cookies") == 0) {
        types = WEBKIT_WEBSITE_DATA_COOKIES;
      }
    }
    auto* call_ctx = new AsyncMethodCallContext(method_call, inst);
    webkit_website_data_manager_clear(inst->data_manager, types, 0,
                                      inst->cancellable,
                                      OnClearWebsiteDataFinished, call_ctx);
    return;
  }

  if (g_strcmp0(method, "pointerEvent") == 0) {
    DispatchPointerToWebView(inst.get(), args);
    g_autoptr(FlMethodResponse) resp = FL_METHOD_RESPONSE(
        fl_method_success_response_new(fl_value_new_bool(true)));
    fl_method_call_respond(method_call, resp, nullptr);
    return;
  }

  g_autoptr(FlMethodResponse) not_impl =
      FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  fl_method_call_respond(method_call, not_impl, nullptr);
}

}  // namespace

static void signage_webview_manager_dispose(GObject* object) {
  SignageWebviewManager* self = SIGNAGE_WEBVIEW_MANAGER(object);
  if (self->views != nullptr) {
    for (auto& kv : *self->views) {
      if (kv.second) {
        kv.second->Destroy();
      }
    }
    self->views->clear();
  }
  if (self->channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->channel, nullptr, nullptr,
                                              nullptr);
  }
  g_clear_object(&self->channel);
  g_clear_object(&self->texture_registrar);
  G_OBJECT_CLASS(signage_webview_manager_parent_class)->dispose(object);
}

static void signage_webview_manager_finalize(GObject* object) {
  SignageWebviewManager* self = SIGNAGE_WEBVIEW_MANAGER(object);
  delete self->views;
  self->views = nullptr;
  G_OBJECT_CLASS(signage_webview_manager_parent_class)->finalize(object);
}

static void signage_webview_manager_class_init(
    SignageWebviewManagerClass* klass) {
  G_OBJECT_CLASS(klass)->dispose = signage_webview_manager_dispose;
  G_OBJECT_CLASS(klass)->finalize = signage_webview_manager_finalize;
}

static void signage_webview_manager_init(SignageWebviewManager* self) {
  self->next_view_id = 0;
  self->views =
      new std::unordered_map<int64_t, std::shared_ptr<LinuxWebViewInstance>>();
}

SignageWebviewManager* signage_webview_manager_new(FlEngine* engine) {
  SignageWebviewManager* self = SIGNAGE_WEBVIEW_MANAGER(
      g_object_new(signage_webview_manager_get_type(), nullptr));
  self->texture_registrar = FL_TEXTURE_REGISTRAR(
      g_object_ref(fl_engine_get_texture_registrar(engine)));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), kChannelName,
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->channel, HandleMethodCall,
                                            self, nullptr);
  return self;
}
