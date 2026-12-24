#ifndef FLUTTER_RUNNER_SIGNAGE_WEBVIEW_PLUGIN_H_
#define FLUTTER_RUNNER_SIGNAGE_WEBVIEW_PLUGIN_H_

#include <flutter_linux/flutter_linux.h>

G_BEGIN_DECLS

G_DECLARE_FINAL_TYPE(SignageWebviewManager,
                     signage_webview_manager,
                     SIGNAGE,
                     WEBVIEW_MANAGER,
                     GObject)

SignageWebviewManager* signage_webview_manager_new(FlEngine* engine);

G_END_DECLS

#endif  // FLUTTER_RUNNER_SIGNAGE_WEBVIEW_PLUGIN_H_
