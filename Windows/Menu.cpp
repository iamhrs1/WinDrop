// "Send to iPhone" in the right-click menu of Windows 11, for files and folders. Windows loads this into a helper process of
// its own while the menu is open. It only starts WinDrop.exe, which lies next to it, with what was selected.
#include <windows.h>
#include <shlwapi.h>
#include <shobjidl_core.h>
#include <new>
#include <string>

// The same number as in AppxManifest.xml.
static constexpr wchar_t Number[] = L"{53540C5F-6FFC-431C-8C4F-F9D1D3C4090E}";

static HMODULE self;
static long alive;

static std::wstring Folder()
{
    std::wstring path(32768, L'\0');
    path.resize(GetModuleFileNameW(self, path.data(), static_cast<DWORD>(path.size())));
    return path.substr(0, path.find_last_of(L'\\') + 1);
}

/// Windows allows 32767 letters for starting a program. With more, the paths go into a file that WinDrop reads and deletes.
static std::wstring WriteList(const std::wstring& lines)
{
    GUID one;
    wchar_t name[40];
    if (FAILED(CoCreateGuid(&one)) || !StringFromGUID2(one, name, ARRAYSIZE(name))) return {};
    std::wstring place = Folder() + L"data";
    CreateDirectoryW(place.c_str(), nullptr);
    place += std::wstring(L"\\list-") + name + L".txt";
    HANDLE file = CreateFileW(place.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) return {};
    DWORD written = 0, size = static_cast<DWORD>(lines.size() * sizeof(wchar_t));
    bool ok = WriteFile(file, lines.data(), size, &written, nullptr) && written == size;
    CloseHandle(file);
    return ok ? place : std::wstring();
}

static HRESULT Send(IShellItemArray* selected)
{
    DWORD count = 0;
    HRESULT result = selected ? selected->GetCount(&count) : E_INVALIDARG;
    if (FAILED(result)) return result;
    std::wstring words, lines;
    for (DWORD i = 0; i < count; i++)
    {
        IShellItem* item = nullptr;
        if (FAILED(selected->GetItemAt(i, &item))) continue;
        PWSTR text = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &text)))
        {
            std::wstring path = text;
            CoTaskMemFree(text);
            lines += path + L"\n";
            if (path.back() == L'\\') path += L'\\';    // or it would protect the quotation mark
            words += L" \"" + path + L"\"";
        }
        item->Release();
    }
    if (lines.empty()) return E_INVALIDARG;

    std::wstring folder = Folder(), program = folder + L"WinDrop.exe", line = L"\"" + program + L"\" --send" + words;
    if (line.size() > 32000)
    {
        std::wstring list = WriteList(lines);
        if (list.empty()) return E_FAIL;
        line = L"\"" + program + L"\" --send-list \"" + list + L"\"";
    }
    STARTUPINFOW start = { sizeof(start) };
    PROCESS_INFORMATION made = {};
    if (!CreateProcessW(program.c_str(), line.data(), nullptr, nullptr, FALSE, 0, nullptr, folder.c_str(), &start, &made)) return HRESULT_FROM_WIN32(GetLastError());
    AllowSetForegroundWindow(made.dwProcessId);
    CloseHandle(made.hThread);
    CloseHandle(made.hProcess);
    return S_OK;
}

template <class T> class Counted : public T
{
    long count = 1;
protected:
    Counted() { InterlockedIncrement(&alive); }
    virtual ~Counted() { InterlockedDecrement(&alive); }
public:
    IFACEMETHODIMP QueryInterface(REFIID wanted, void** out) override
    {
        if (!out) return E_POINTER;
        *out = nullptr;
        if (wanted != __uuidof(IUnknown) && wanted != __uuidof(T)) return E_NOINTERFACE;
        *out = static_cast<T*>(this);
        AddRef();
        return S_OK;
    }
    IFACEMETHODIMP_(ULONG) AddRef() override { return InterlockedIncrement(&count); }
    IFACEMETHODIMP_(ULONG) Release() override { long left = InterlockedDecrement(&count); if (!left) delete this; return left; }
};

class Command final : public Counted<IExplorerCommand>
{
    // Asked every time the menu opens, so nothing here may take long.
    IFACEMETHODIMP GetTitle(IShellItemArray*, PWSTR* text) override { return SHStrDupW(L"Send to iPhone", text); }
    IFACEMETHODIMP GetIcon(IShellItemArray*, PWSTR* text) override
    {
        *text = nullptr;
        try { return SHStrDupW((Folder() + L"WinDrop.exe,0").c_str(), text); } catch (...) { return E_OUTOFMEMORY; }
    }
    IFACEMETHODIMP GetToolTip(IShellItemArray*, PWSTR* text) override { *text = nullptr; return E_NOTIMPL; }
    IFACEMETHODIMP GetCanonicalName(GUID* name) override { return CLSIDFromString(Number, name); }
    IFACEMETHODIMP GetState(IShellItemArray*, BOOL, EXPCMDSTATE* state) override { *state = ECS_ENABLED; return S_OK; }
    IFACEMETHODIMP GetFlags(EXPCMDFLAGS* flags) override { *flags = ECF_DEFAULT; return S_OK; }
    IFACEMETHODIMP EnumSubCommands(IEnumExplorerCommand** all) override { *all = nullptr; return E_NOTIMPL; }
    IFACEMETHODIMP Invoke(IShellItemArray* selected, IBindCtx*) override { try { return Send(selected); } catch (...) { return E_OUTOFMEMORY; } }
};

class Factory final : public Counted<IClassFactory>
{
    IFACEMETHODIMP CreateInstance(IUnknown* outer, REFIID wanted, void** out) override
    {
        *out = nullptr;
        if (outer) return CLASS_E_NOAGGREGATION;
        auto made = new (std::nothrow) Command();
        if (!made) return E_OUTOFMEMORY;
        HRESULT result = made->QueryInterface(wanted, out);
        made->Release();
        return result;
    }
    IFACEMETHODIMP LockServer(BOOL lock) override { if (lock) InterlockedIncrement(&alive); else InterlockedDecrement(&alive); return S_OK; }
};

#pragma comment(linker, "/EXPORT:DllGetClassObject,PRIVATE")
#pragma comment(linker, "/EXPORT:DllCanUnloadNow,PRIVATE")

STDAPI DllGetClassObject(REFCLSID number, REFIID wanted, void** out)
{
    *out = nullptr;
    CLSID own;
    if (FAILED(CLSIDFromString(Number, &own)) || number != own) return CLASS_E_CLASSNOTAVAILABLE;
    auto made = new (std::nothrow) Factory();
    if (!made) return E_OUTOFMEMORY;
    HRESULT result = made->QueryInterface(wanted, out);
    made->Release();
    return result;
}

STDAPI DllCanUnloadNow() { return alive ? S_FALSE : S_OK; }

BOOL WINAPI DllMain(HMODULE module, DWORD reason, void*)
{
    if (reason == DLL_PROCESS_ATTACH) { self = module; DisableThreadLibraryCalls(module); }
    return TRUE;
}
