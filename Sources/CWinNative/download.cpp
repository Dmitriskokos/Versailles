// SHA-256 and file stamps for downloads.

#ifndef NOMINMAX
#define NOMINMAX
#endif

#include "versailles_win_native.h"

#include <windows.h>
#include <bcrypt.h>

#include <string>
#include <vector>

namespace {

std::wstring wide(const char* utf8) {
    if (!utf8) return {};
    int count = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring text(count > 0 ? count - 1 : 0, L'\0');
    if (count > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, text.data(), count);
    return text;
}

} // namespace

int versailles_win_sha256(const char* path_utf8, char hex[65]) {
    HANDLE file = CreateFileW(wide(path_utf8).c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_FLAG_SEQUENTIAL_SCAN, nullptr);
    if (file == INVALID_HANDLE_VALUE) return 0;
    BCRYPT_HASH_HANDLE hash = nullptr;
    bool ok = BCRYPT_SUCCESS(BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr, 0, 0));
    std::vector<UCHAR> buffer(1 << 20);
    for (DWORD read = 0; ok;) {
        ok = ReadFile(file, buffer.data(), static_cast<DWORD>(buffer.size()), &read, nullptr) != 0;
        if (!ok || read == 0) break;
        ok = BCRYPT_SUCCESS(BCryptHashData(hash, buffer.data(), read, 0));
    }
    UCHAR digest[32]{};
    ok = ok && BCRYPT_SUCCESS(BCryptFinishHash(hash, digest, sizeof(digest), 0));
    if (hash) BCryptDestroyHash(hash);
    CloseHandle(file);
    if (!ok) return 0;
    for (int i = 0; i < 32; ++i) {
        hex[i * 2] = "0123456789abcdef"[digest[i] >> 4];
        hex[i * 2 + 1] = "0123456789abcdef"[digest[i] & 15];
    }
    hex[64] = 0;
    return 1;
}

// Opened as versailles_win_sha256 opens it: while somebody writes to the file there is no stamp either.
// The time of the last change moves even when the time of the last write is put back.
int versailles_win_file_stamp(const char* path_utf8, uint64_t stamp[5]) {
    HANDLE file = CreateFileW(wide(path_utf8).c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr);
    if (file == INVALID_HANDLE_VALUE) return 0;
    BY_HANDLE_FILE_INFORMATION information{};
    FILE_BASIC_INFO times{};
    const bool ok = GetFileInformationByHandle(file, &information) != 0
        && GetFileInformationByHandleEx(file, FileBasicInfo, &times, sizeof(times)) != 0 && times.ChangeTime.QuadPart != 0;
    CloseHandle(file);
    if (!ok) return 0;
    stamp[0] = information.dwVolumeSerialNumber;
    stamp[1] = static_cast<uint64_t>(information.nFileIndexHigh) << 32 | information.nFileIndexLow;
    stamp[2] = static_cast<uint64_t>(information.nFileSizeHigh) << 32 | information.nFileSizeLow;
    stamp[3] = static_cast<uint64_t>(information.ftLastWriteTime.dwHighDateTime) << 32 | information.ftLastWriteTime.dwLowDateTime;
    stamp[4] = static_cast<uint64_t>(times.ChangeTime.QuadPart);
    return 1;
}

int versailles_win_sha256_bytes(const uint8_t* data, size_t size, char hex[65]) {
    if (!hex || (size > 0 && !data)) return 0;
    BCRYPT_HASH_HANDLE hash = nullptr;
    bool ok = BCRYPT_SUCCESS(BCryptCreateHash(BCRYPT_SHA256_ALG_HANDLE, &hash, nullptr, 0, nullptr, 0, 0));
    if (ok && size > 0) {
        ok = BCRYPT_SUCCESS(BCryptHashData(hash, const_cast<PUCHAR>(data), static_cast<ULONG>(size), 0));
    }
    UCHAR digest[32]{};
    ok = ok && BCRYPT_SUCCESS(BCryptFinishHash(hash, digest, sizeof(digest), 0));
    if (hash) BCryptDestroyHash(hash);
    if (!ok) return 0;
    for (int i = 0; i < 32; ++i) {
        hex[i * 2] = "0123456789abcdef"[digest[i] >> 4];
        hex[i * 2 + 1] = "0123456789abcdef"[digest[i] & 15];
    }
    hex[64] = 0;
    return 1;
}
