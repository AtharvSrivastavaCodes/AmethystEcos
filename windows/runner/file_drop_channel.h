#ifndef RUNNER_FILE_DROP_CHANNEL_H_
#define RUNNER_FILE_DROP_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <windows.h>

// Native OLE drop target that forwards file drag events to the
// "io.amethystecos/file_drop" method channel.
class FileDropTarget;

FileDropTarget* RegisterFileDropTarget(flutter::BinaryMessenger* messenger,
                                       HWND window);
void UnregisterFileDropTarget(FileDropTarget* target, HWND window);

#endif  // RUNNER_FILE_DROP_CHANNEL_H_
