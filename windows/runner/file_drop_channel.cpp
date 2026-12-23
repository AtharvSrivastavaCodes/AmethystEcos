// Native Windows file drag-and-drop for Amethyst Table.
//
// Registers an IDropTarget on the Flutter view window. Drag hover and dropped
// paths are sent to Dart over the "io.amethystecos/file_drop" method channel.
// Only CF_HDROP (real filesystem paths from Explorer or another file manager)
// is accepted; the dropped data is never loaded into memory here.

#include "file_drop_channel.h"

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <ole2.h>
#include <shellapi.h>

#include <memory>
#include <string>
#include <vector>

namespace {

std::string WideToUtf8(const wchar_t* wide) {
  if (wide == nullptr || wide[0] == L'\0') return {};
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0,
                                         nullptr, nullptr);
  if (size <= 1) return {};
  std::string out(static_cast<size_t>(size - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), size - 1, nullptr,
                        nullptr);
  return out;
}

bool HasDroppedFiles(IDataObject* data) {
  if (data == nullptr) return false;
  FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  return data->QueryGetData(&format) == S_OK;
}

std::vector<std::string> ExtractDroppedPaths(IDataObject* data) {
  std::vector<std::string> paths;
  if (data == nullptr) return paths;
  FORMATETC format = {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) return paths;
  HDROP drop = static_cast<HDROP>(::GlobalLock(medium.hGlobal));
  if (drop != nullptr) {
    const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
    for (UINT i = 0; i < count; i++) {
      const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
      if (length == 0) continue;
      std::wstring path(length + 1, L'\0');
      if (::DragQueryFileW(drop, i, path.data(), length + 1) > 0) {
        path.resize(length);
        paths.push_back(WideToUtf8(path.c_str()));
      }
    }
    ::GlobalUnlock(medium.hGlobal);
  }
  ::ReleaseStgMedium(&medium);
  return paths;
}

}  // namespace

class FileDropTarget : public IDropTarget {
 public:
  explicit FileDropTarget(flutter::BinaryMessenger* messenger)
      : channel_(std::make_unique<
                 flutter::MethodChannel<flutter::EncodableValue>>(
            messenger, "io.amethystecos/file_drop",
            &flutter::StandardMethodCodec::GetInstance())) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** object) override {
    if (object == nullptr) return E_NOINTERFACE;
    if (riid == IID_IUnknown || riid == IID_IDropTarget) {
      *object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&references_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG count = ::InterlockedDecrement(&references_);
    if (count == 0) delete this;
    return static_cast<ULONG>(count);
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD,
                                      POINTL, DWORD* effect) override {
    const bool accepts = HasDroppedFiles(data);
    if (effect != nullptr) {
      *effect = accepts ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    }
    if (accepts && !hovering_) {
      hovering_ = true;
      Send("dragEnter", nullptr);
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD, POINTL, DWORD* effect) override {
    if (effect != nullptr) {
      *effect = hovering_ ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (hovering_) {
      hovering_ = false;
      Send("dragLeave", nullptr);
    }
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD, POINTL,
                                 DWORD* effect) override {
    hovering_ = false;
    const std::vector<std::string> paths = ExtractDroppedPaths(data);
    if (paths.empty()) {
      if (effect != nullptr) *effect = DROPEFFECT_NONE;
      return S_OK;
    }
    flutter::EncodableList list;
    for (const std::string& path : paths) list.emplace_back(path);
    Send("drop", std::make_unique<flutter::EncodableValue>(list));
    if (effect != nullptr) *effect = DROPEFFECT_COPY;
    return S_OK;
  }

 private:
  void Send(const char* method,
            std::unique_ptr<flutter::EncodableValue> arguments) {
    channel_->InvokeMethod(method, std::move(arguments), nullptr);
  }

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  LONG references_ = 1;
  bool hovering_ = false;
};

FileDropTarget* RegisterFileDropTarget(flutter::BinaryMessenger* messenger,
                                       HWND window) {
  if (messenger == nullptr || window == nullptr) return nullptr;
  FileDropTarget* target = new FileDropTarget(messenger);
  if (FAILED(::RegisterDragDrop(window, target))) {
    target->Release();
    return nullptr;
  }
  return target;
}

void UnregisterFileDropTarget(FileDropTarget* target, HWND window) {
  if (target == nullptr) return;
  if (window != nullptr) ::RevokeDragDrop(window);
  target->Release();
}
