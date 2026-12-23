// Native Linux file drag-and-drop for Amethyst Table.
//
// Installs a GTK drag destination on the Flutter view for text/uri-list.
// Hover events and dropped filesystem paths are sent to Dart over the
// "io.amethystecos/file_drop" method channel. The file contents are read by
// Dart only after the user picks an ecosystem.

#include <flutter_linux/flutter_linux.h>
#include <gtk/gtk.h>

#include <string>
#include <vector>

namespace {

struct DropContext {
  FlMethodChannel* channel = nullptr;
  gboolean hovering = FALSE;
};

void drop_context_free(gpointer data) {
  DropContext* context = static_cast<DropContext*>(data);
  if (context->channel != nullptr) g_object_unref(context->channel);
  delete context;
}

void send_event(DropContext* context, const gchar* method, FlValue* arguments) {
  if (context->channel == nullptr) return;
  fl_method_channel_invoke_method(context->channel, method, arguments, nullptr,
                                  nullptr, nullptr);
  if (arguments != nullptr) fl_value_unref(arguments);
}

gboolean on_drag_motion(GtkWidget* widget, GdkDragContext* context, gint x,
                        gint y, guint time, DropContext* drop) {
  if (!drop->hovering) {
    drop->hovering = TRUE;
    send_event(drop, "dragEnter", nullptr);
  }
  // Returning FALSE lets GTK's default drag-destination handler accept the
  // motion and keep the drop active.
  return FALSE;
}

void on_drag_leave(GtkWidget* widget, GdkDragContext* context, guint time,
                   DropContext* drop) {
  if (drop->hovering) {
    drop->hovering = FALSE;
    send_event(drop, "dragLeave", nullptr);
  }
}

void on_drag_data_received(GtkWidget* widget, GdkDragContext* context, gint x,
                           gint y, GtkSelectionData* data, guint info,
                           guint time, DropContext* drop) {
  drop->hovering = FALSE;
  gchar** uris = gtk_selection_data_get_uris(data);
  std::vector<std::string> paths;
  if (uris != nullptr) {
    for (int i = 0; uris[i] != nullptr; i++) {
      gchar* filename = g_filename_from_uri(uris[i], nullptr, nullptr);
      if (filename != nullptr) {
        paths.emplace_back(filename);
        g_free(filename);
      }
    }
    g_strfreev(uris);
  }
  if (!paths.empty()) {
    FlValue* list = fl_value_new_list();
    for (const std::string& path : paths) {
      fl_value_append_take(list, fl_value_new_string(path.c_str()));
    }
    send_event(drop, "drop", list);
  }
  gtk_drag_finish(context, TRUE, FALSE, time);
}

}  // namespace

void amethyst_file_drop_register(FlView* view) {
  GtkWidget* widget = GTK_WIDGET(view);
  DropContext* context = new DropContext();
  context->channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "io.amethystecos/file_drop",
      FL_METHOD_CODEC(fl_standard_method_codec_new()));
  g_object_set_data_full(G_OBJECT(widget), "amethyst-file-drop", context,
                         drop_context_free);
  GtkTargetEntry targets[] = {{(gchar*)"text/uri-list", 0, 0}};
  gtk_drag_dest_set(widget, GTK_DEST_DEFAULT_ALL, targets,
                    G_N_ELEMENTS(targets), GDK_ACTION_COPY);
  g_signal_connect(widget, "drag-motion", G_CALLBACK(on_drag_motion), context);
  g_signal_connect(widget, "drag-leave", G_CALLBACK(on_drag_leave), context);
  g_signal_connect(widget, "drag-data-received",
                   G_CALLBACK(on_drag_data_received), context);
}
