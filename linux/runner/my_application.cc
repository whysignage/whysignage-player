#include "my_application.h"

#include <flutter_linux/flutter_linux.h>

#include "flutter/generated_plugin_registrant.h"
#include "signage_webview_plugin.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* main_window;
  FlMethodChannel* window_channel;
  SignageWebviewManager* webview_manager;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

static void window_control_method_call_cb(FlMethodChannel* channel,
                                          FlMethodCall* method_call,
                                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "getDisplayInfo") == 0) {
    int width = 1920;
    int height = 1080;
    int scale = 1;
    GdkDisplay* display = gdk_display_get_default();
    if (display != nullptr) {
      GdkMonitor* mon = gdk_display_get_primary_monitor(display);
      if (mon == nullptr && gdk_display_get_n_monitors(display) > 0) {
        mon = gdk_display_get_monitor(display, 0);
      }
      if (mon != nullptr) {
        GdkRectangle geom;
        gdk_monitor_get_geometry(mon, &geom);
        scale = gdk_monitor_get_scale_factor(mon);
        width = geom.width * scale;
        height = geom.height * scale;
      }
    }
    g_autofree gchar* res_str = g_strdup_printf("%dx%d", width, height);
    g_autoptr(FlValue) map = fl_value_new_map();
    fl_value_set_string_take(map, "width", fl_value_new_int(width));
    fl_value_set_string_take(map, "height", fl_value_new_int(height));
    fl_value_set_string_take(map, "scale", fl_value_new_float(static_cast<double>(scale)));
    fl_value_set_string_take(map, "resolution", fl_value_new_string(res_str));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(map));
  } else if (g_strcmp0(method, "getDisplayOutputs") == 0) {
    g_autoptr(FlValue) list = fl_value_new_list();
    GdkDisplay* display = gdk_display_get_default();
    if (display != nullptr) {
      int n = gdk_display_get_n_monitors(display);
      for (int i = 0; i < n; i++) {
        GdkMonitor* mon = gdk_display_get_monitor(display, i);
        if (mon == nullptr) continue;
        GdkRectangle geom;
        gdk_monitor_get_geometry(mon, &geom);
        int scale = gdk_monitor_get_scale_factor(mon);
        int physW = geom.width * scale;
        int physH = geom.height * scale;
        const char* model = gdk_monitor_get_model(mon);
        g_autofree gchar* port = g_strdup_printf("HDMI-%d", i + 1);
        g_autofree gchar* res = g_strdup_printf("%dx%d", physW, physH);
        g_autoptr(FlValue) entry = fl_value_new_map();
        fl_value_set_string_take(entry, "output_port", fl_value_new_string(port));
        if (model != nullptr) {
          fl_value_set_string_take(entry, "name", fl_value_new_string(model));
        }
        fl_value_set_string_take(entry, "connected", fl_value_new_bool(true));
        fl_value_set_string_take(entry, "primary", fl_value_new_bool(gdk_monitor_is_primary(mon)));
        fl_value_set_string_take(entry, "width", fl_value_new_int(physW));
        fl_value_set_string_take(entry, "height", fl_value_new_int(physH));
        fl_value_set_string_take(entry, "detected_resolution", fl_value_new_string(res));
        fl_value_append(list, entry);
      }
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(list));
  } else if (g_strcmp0(method, "setWindowMode") == 0 && self->main_window != nullptr) {
    FlValue* args = fl_method_call_get_args(method_call);
    bool fullscreen = false;
    bool always_on_top = false;
    bool kiosk_mode = false;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* fs = fl_value_lookup_string(args, "fullscreen");
      FlValue* top = fl_value_lookup_string(args, "always_on_top");
      FlValue* kiosk = fl_value_lookup_string(args, "kiosk_mode");
      if (fs != nullptr && fl_value_get_type(fs) == FL_VALUE_TYPE_BOOL) {
        fullscreen = fl_value_get_bool(fs);
      }
      if (top != nullptr && fl_value_get_type(top) == FL_VALUE_TYPE_BOOL) {
        always_on_top = fl_value_get_bool(top);
      }
      if (kiosk != nullptr && fl_value_get_type(kiosk) == FL_VALUE_TYPE_BOOL) {
        kiosk_mode = fl_value_get_bool(kiosk);
      }
    }
    gtk_window_set_keep_above(self->main_window, always_on_top || kiosk_mode);
    if (fullscreen || kiosk_mode) {
      gtk_window_set_decorated(self->main_window, FALSE);
      gtk_window_fullscreen(self->main_window);
    } else {
      gtk_window_unfullscreen(self->main_window);
      gtk_window_set_decorated(self->main_window, TRUE);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_bool(true)));
  } else if (g_strcmp0(method, "setCursorVisible") == 0 && self->main_window != nullptr) {
    FlValue* args = fl_method_call_get_args(method_call);
    bool visible = true;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* vis = fl_value_lookup_string(args, "visible");
      if (vis != nullptr && fl_value_get_type(vis) == FL_VALUE_TYPE_BOOL) {
        visible = fl_value_get_bool(vis);
      }
    }
    GdkWindow* gdk_win = gtk_widget_get_window(GTK_WIDGET(self->main_window));
    if (gdk_win != nullptr) {
      GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(self->main_window));
      g_autoptr(GdkCursor) cursor = gdk_cursor_new_from_name(display, visible ? "default" : "none");
      gdk_window_set_cursor(gdk_win, cursor);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(fl_value_new_bool(true)));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  fl_method_call_respond(method_call, response, nullptr);
}

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);

  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->main_window = window;
  gtk_window_set_default_size(window, 1280, 720);

  // If you want to use a header bar, uncomment the following lines.
  // Header bars are commonly used in GNOME based desktop environments and
  // allow additional widgets to be added to the title bar.
  // See https://docs.gtk.org/gtk3/class.HeaderBar.html
  // GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
  // gtk_widget_show(GTK_WIDGET(header_bar));
  // gtk_header_bar_set_show_close_button(header_bar, TRUE);
  // gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));

  gtk_window_set_title(window, "WhySignage Player");

  int requested_output = -1;
  if (self->dart_entrypoint_arguments != nullptr) {
    for (int i = 0; self->dart_entrypoint_arguments[i] != nullptr; i++) {
      const char* arg = self->dart_entrypoint_arguments[i];
      if (g_str_has_prefix(arg, "--output=")) {
        const char* val = arg + 9;
        if (g_str_has_prefix(val, "HDMI-")) {
          requested_output = g_ascii_strtoll(val + 5, nullptr, 10) - 1;
        } else {
          requested_output = g_ascii_strtoll(val, nullptr, 10);
        }
      }
    }
  }
  if (requested_output >= 0) {
    GdkDisplay* disp = gdk_display_get_default();
    if (disp != nullptr && requested_output < gdk_display_get_n_monitors(disp)) {
      GdkMonitor* mon = gdk_display_get_monitor(disp, requested_output);
      if (mon != nullptr) {
        GdkRectangle geom;
        gdk_monitor_get_geometry(mon, &geom);
        gtk_window_move(window, geom.x, geom.y);
      }
    }
  }

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "whysignage/window_control",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(
      self->window_channel, window_control_method_call_cb, self, nullptr);

  self->webview_manager = signage_webview_manager_new(fl_view_get_engine(view));

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  g_clear_object(&self->webview_manager);
  g_clear_object(&self->window_channel);
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
