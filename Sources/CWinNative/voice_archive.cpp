// Only the voice package format: one non-randomized bzip2 stream of regular tar files and directories.
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <vector>
#if defined(_WIN32)
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <fcntl.h>
#include <io.h>
#else
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

namespace {
using Byte = uint8_t;
using Clock = std::chrono::steady_clock;
namespace fs = std::filesystem;

struct Invalid {};
void require(bool condition) {
    if (!condition) throw Invalid{};
}

// The staging folder is empty by contract: a library name that is already
// there (file, link or folder) is an error, never something to write over.
// The create is the check, so nothing can slip between looking and opening.
std::FILE* createNew(const fs::path& path) {
#if defined(_WIN32)
    const std::wstring wide = path.wstring();
    HANDLE file = CreateFileW(wide.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    require(file != INVALID_HANDLE_VALUE);
    int handle = _open_osfhandle(reinterpret_cast<intptr_t>(file), _O_BINARY);
    require(handle >= 0);
    std::FILE* stream = _fdopen(handle, "wb");
    require(stream != nullptr);
    return stream;
#else
    int handle = ::open(path.c_str(), O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0644);
    require(handle >= 0);
    std::FILE* stream = ::fdopen(handle, "wb");
    require(stream != nullptr);
    return stream;
#endif
}

class Tar {
    fs::path folder;
    std::string prefix, longName;
    std::FILE* output = nullptr;
    size_t remaining = 0, total = 0, zeros = 0;
    unsigned found = 0;
    bool readingName = false;
    Byte block[512];

    static uint64_t octal(const Byte* field, size_t length) {
        size_t i = 0;
        uint64_t value = 0;
        for (; i < length && field[i] >= '0' && field[i] <= '7'; ++i) value = value * 8 + field[i] - '0';
        require(i > 0 && i < length);
        for (; i < length; ++i) require(!field[i] || field[i] == ' ');
        return value;
    }

    static std::string name(const Byte* data, size_t size) {
        auto end = std::find(data, data + size, 0);
        require(end != data && std::all_of(end, data + size, [](Byte b) { return !b; }));
        std::string path(data, end);
        require(path.front() != '/' && path.find("..") == std::string::npos &&
                path.find_first_of("\\:") == std::string::npos);
        return path;
    }

    void header() {
        if (std::all_of(block, block + 512, [](Byte b) { return !b; })) {
            require(longName.empty());
            ++zeros;
            return;
        }
        require(!zeros && !std::memcmp(block + 257, "ustar", 5));
        // No ustar path prefix, links, sparse files or extended attributes.
        require(std::all_of(block + 345, block + 500, [](Byte b) { return !b; }));
        unsigned sum = 0;
        for (int i = 0; i < 512; ++i) sum += i >= 148 && i < 156 ? ' ' : block[i];
        require(sum == octal(block + 148, 8));
        remaining = octal(block + 124, 12);
        require(remaining <= 16 * 1024 * 1024);
        auto path = name(block, 100);
        const Byte type = block[156];
        if (type == 'L') {
            // Two executable names in the pinned package need a GNU long-name record.
            require(path == "././@LongLink" && longName.empty() && remaining > 100 && remaining <= 512);
            readingName = true;
            return;
        }
        if (!longName.empty()) {
            require(longName.substr(0, 100) == path);
            path = longName;
            longName.clear();
        }
        if (type == '5') {
            require(!remaining);
            return;
        }
        require(type == '0' || !type);
        const char* libraries[] = {"onnxruntime.dll", "sherpa-onnx-c-api.dll"};
        for (unsigned i = 0; i < 2; ++i) {
            if (path != prefix + libraries[i]) continue;
            require(remaining && !(found & (1u << i)) && !output);
            found |= 1u << i;
            output = createNew(folder / libraries[i]);
        }
    }

public:
    Tar(fs::path directory, const std::string& source) : folder(directory), prefix(source + "/") {}
    ~Tar() {
        if (output) std::fclose(output);
    }
    Tar(const Tar&) = delete;
    Tar& operator=(const Tar&) = delete;

    void put(Byte byte) {
        require(total < 64 * 1024 * 1024);
        block[total++ % 512] = byte;
        if (total % 512) return;
        if (!remaining) return header();
        const size_t count = std::min(remaining, sizeof(block));
        if (readingName) {
            require(!block[count - 1]);
            longName = name(block, count);
            readingName = false;
        }
        if (output) require(std::fwrite(block, 1, count, output) == count);
        remaining -= count;
        if (!remaining && output) {
            require(std::fclose(output) == 0);
            output = nullptr;
        }
    }

    bool complete() const { return total % 512 == 0 && zeros >= 2 && found == 3; }
};

class Bits {
    std::ifstream file;
    Byte buffer[32768];
    size_t offset = 0, size = 0, total = 0;
    uint64_t bits = 0;
    unsigned left = 0;
    const Clock::time_point deadline = Clock::now() + std::chrono::seconds(30);

    bool refill() {
        checkTime();
        file.read(reinterpret_cast<char*>(buffer), sizeof(buffer));
        size = file.gcount();
        offset = 0;
        total += size;
        require(!file.bad() && total <= 24 * 1024 * 1024 && (size || file.eof()));
        return size != 0;
    }

public:
    explicit Bits(const fs::path& path) : file(path, std::ios::binary) { require(file.is_open()); }
    void checkTime() const { require(Clock::now() < deadline); }

    uint32_t take(unsigned count) {
        while (left < count) {
            require(offset < size || refill());
            bits = (bits << 8) | buffer[offset++];
            left += 8;
        }
        left -= count;
        return static_cast<uint32_t>(bits >> left) & static_cast<uint32_t>((uint64_t{1} << count) - 1);
    }

    bool end() { return !take(left) && offset == size && !refill(); }
};

// Canonical Huffman codes are consecutive for each length, in alphabet order.
struct Codes {
    unsigned firstLength = 20, first[21]{}, limit[21]{}, base[21]{}, symbols[258]{};

    void read(Bits& input, unsigned count) {
        unsigned lengths[258], length = input.take(5);
        for (unsigned i = 0; i < count; ++i) {
            while (true) {
                require(length >= 1 && length <= 20);
                if (!input.take(1)) break;
                if (input.take(1)) --length;
                else ++length;
            }
            firstLength = std::min(firstLength, length);
            lengths[i] = length;
        }
        unsigned index = 0, code = 0;
        for (unsigned n = firstLength; n <= 20; ++n) {
            first[n] = code;
            base[n] = index;
            for (unsigned i = 0; i < count; ++i) {
                if (lengths[i] == n) {
                    symbols[index++] = i;
                    ++code;
                }
            }
            limit[n] = code;
            require(code <= (1u << n));
            code *= 2;
        }
    }

    unsigned next(Bits& input) const {
        unsigned n = firstLength, code = input.take(n);
        while (code >= limit[n]) {
            require(++n <= 20);
            code = code * 2 + input.take(1);
        }
        return symbols[base[n] + code - first[n]];
    }
};

Byte moveToFront(Byte* list, unsigned index) {
    const Byte value = list[index];
    std::memmove(list + 1, list, index);
    return list[0] = value;
}

size_t readBlock(Bits& input, std::vector<uint32_t>& block) {
    Byte alphabet[256];
    unsigned count = 0, groups = input.take(16);
    for (unsigned i = 0; i < 256; ++i) {
        if ((groups & (0x8000u >> (i / 16))) && input.take(1)) alphabet[count++] = static_cast<Byte>(i);
    }
    unsigned tables = input.take(3), selections = input.take(15);
    require(count && tables >= 2 && tables <= 6 && selections && selections <= 18002);
    Byte order[] = {0, 1, 2, 3, 4, 5};
    std::vector<Byte> selectors(selections);
    for (auto& selected : selectors) {
        unsigned i = 0;
        while (input.take(1)) require(++i < tables);
        selected = moveToFront(order, i);
    }
    Codes codes[6];
    for (unsigned i = 0; i < tables; ++i) codes[i].read(input, count + 2);

    size_t size = 0, weight = 1;
    for (Byte table : selectors) {
        for (int i = 0; i < 50; ++i) {
            unsigned symbol = codes[table].next(input);
            if (symbol == count + 1) return size;
            if (symbol < 2) {
                // RUNA and RUNB encode runs of the first byte with increasing powers of two.
                size_t repeat = (symbol + 1) * weight;
                require(repeat <= block.size() - size);
                std::fill_n(block.data() + size, repeat, alphabet[0]);
                size += repeat;
                weight *= 2;
            } else {
                require(size < block.size());
                block[size++] = moveToFront(alphabet, symbol - 1);
                weight = 1;
            }
        }
    }
    throw Invalid{};
}

uint32_t unpackBlock(Bits& input, std::vector<uint32_t>& block, Tar& tar) {
    require(!input.take(1)); // Randomized blocks predate the engine.
    unsigned row = input.take(24);
    const size_t size = readBlock(input, block);
    require(row < size);

    // Invert the Burrows-Wheeler transform. The low byte stays in place, the high bits link sorted rows.
    uint32_t start[257]{};
    for (size_t i = 0; i < size; ++i) ++start[block[i] + 1];
    for (int i = 1; i <= 256; ++i) start[i] += start[i - 1];
    for (uint32_t i = 0; i < size; ++i) block[start[block[i] & 255]++] |= i << 8;

    static constexpr auto crcTable = [] {
        std::array<uint32_t, 256> table{};
        for (uint32_t i = 0; i < 256; ++i) {
            uint32_t value = i << 24;
            for (int j = 0; j < 8; ++j) value = (value << 1) ^ (value >> 31 ? 0x04c11db7u : 0);
            table[i] = value;
        }
        return table;
    }();
    uint32_t crc = ~0u;
    Byte last = 0;
    unsigned run = 0;
    for (size_t i = 0; i < size; ++i) {
        row = block[row] >> 8;
        Byte byte = static_cast<Byte>(block[row]);
        unsigned repeat = 1;
        if (run == 4) {
            repeat = byte;
            byte = last;
            run = 0;
        } else {
            run = byte == last ? run + 1 : 1;
            last = byte;
        }
        while (repeat--) {
            crc = (crc << 8) ^ crcTable[(crc >> 24) ^ byte];
            tar.put(byte);
        }
        if (!(i % 16384)) input.checkTime();
    }
    require(run != 4);
    return ~crc;
}
} // namespace

extern "C" int versailles_win_unpack_voice(const char* archive, const char* staging, const char* source) {
    if (!archive || !staging || !source) return 0;
    try {
        Bits input(fs::u8path(archive));
        Tar tar(fs::u8path(staging), source);
        require(input.take(24) == 0x425a68); // BZh
        unsigned level = input.take(8) - '0';
        require(level >= 1 && level <= 9);
        std::vector<uint32_t> block(level * 100000);
        uint32_t combined = 0;
        for (;;) {
            input.checkTime();
            auto marker = uint64_t{input.take(24)} << 24;
            marker |= input.take(24);
            auto crc = input.take(32);
            if (marker == 0x177245385090) return crc == combined && input.end() && tar.complete();
            require(marker == 0x314159265359 && unpackBlock(input, block, tar) == crc);
            combined = ((combined << 1) | (combined >> 31)) ^ crc;
        }
    } catch (...) {
        return 0;
    }
}
