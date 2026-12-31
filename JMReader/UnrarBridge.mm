// JM+ portions only, where authorized: AGPL-3.0-only with the UnRAR
// exception in LICENSE-EXCEPTION.md. See COPYRIGHT.md for scope.
/*
UnRAR source code may be used in any software to handle
      RAR archives without limitations free of charge, but cannot be
      used to develop RAR (WinRAR) compatible archiver and to
      re-create RAR compression algorithm, which is proprietary.
      Distribution of modified UnRAR source code in separate form
      or as a part of other software is permitted, provided that
      full text of this paragraph, starting from "UnRAR source code"
      words, is included in license, or in documentation if license
      is not available, and in source code comments of resulting package.
*/
#import "UnrarBridge.h"
#include "Unrar/rar.hpp"
#include "Unrar/dll.hpp"
#include <cwchar>

namespace {
constexpr uint64_t MiB = 1024ull * 1024;
constexpr uint64_t maxOutput = 16ull * 1024 * MiB;
struct ExtractionBudget {
    __unsafe_unretained NSProgress *cancellation;
    uint64_t remaining;
    uint64_t entry;
    bool stopped;
};

bool hasSpace(NSString *path, uint64_t bytes) {
    NSDictionary *info = [NSFileManager.defaultManager attributesOfFileSystemForPath:path error:nil];
    NSNumber *available = info[NSFileSystemFreeSize];
    return available && available.unsignedLongLongValue >= bytes + 128 * MiB;
}

struct Session {
    HANDLE archive;
    ~Session() { if (archive) RARCloseArchive(archive); }
};

NSString *entryPath(const RARHeaderDataEx &item) {
    if (item.RedirType != 0) return nil;
    const size_t count = wcsnlen(item.FileNameW, 1024);
    if (!count || count >= 1023) return nil;
    NSString *decoded = [[NSString alloc] initWithBytes:item.FileNameW
        length:count * sizeof(wchar_t) encoding:NSUTF32LittleEndianStringEncoding];
    NSString *path = [decoded stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    if (!path.length || [path hasPrefix:@"/"] || [path containsString:@":"]) return nil;
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        if ([part isEqualToString:@".."]) return nil;
        if (part.length && ![part isEqualToString:@"."]) [parts addObject:part];
    }
    return parts.count && parts.count <= 128 ? [parts componentsJoinedByString:@"/"] : nil;
}

NSArray<NSString *> *reject(int code, NSError **outError) {
    NSString *description = [NSString stringWithFormat:@"无法解压 RAR（%d）", code];
    if (code == ERAR_MISSING_PASSWORD || code == ERAR_BAD_PASSWORD)
        description = @"暂不支持加密 RAR";
    if (code == -100) description = @"已取消 RAR 导入";
    if (code == -101) description = @"RAR 条目、展开大小或可用空间超过安全范围";
    if (outError) *outError = [NSError errorWithDomain:@"UnrarBridge" code:code
        userInfo:@{NSLocalizedDescriptionKey:description}];
    return nil;
}
}

@implementation UnrarBridge
+ (NSArray<NSString *> *)extractArchiveAtPath:(NSString *)source
                                  toDirectory:(NSString *)folder
                                  cancellation:(NSProgress *)cancellation
                                        error:(NSError **)failure {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *prior = [fm contentsOfDirectoryAtPath:folder error:failure];
    if (!prior) return nil;
    if (prior.count) return reject(ERAR_ECREATE, failure);

    RAROpenArchiveDataEx options = {};
    options.OpenMode = RAR_OM_EXTRACT;
    ExtractionBudget budget{cancellation, maxOutput, 0, false};
    options.UserData = reinterpret_cast<LPARAM>(&budget);
    options.Callback = [](UINT event, LPARAM context, LPARAM, LPARAM length) -> int {
        auto *state = reinterpret_cast<ExtractionBudget *>(context);
        if (!state || state->cancellation.cancelled) return -1;
        if (event == UCM_NEEDPASSWORD || event == UCM_NEEDPASSWORDW ||
            event == UCM_CHANGEVOLUME || event == UCM_CHANGEVOLUMEW) return -1;
        if (event == UCM_PROCESSDATA) {
            if (length < 0 || static_cast<uint64_t>(length) > state->entry ||
                static_cast<uint64_t>(length) > state->remaining) {
                state->stopped = true;
                return -1;
            }
            state->remaining -= length;
            state->entry -= length;
        }
        return 0;
    };
    options.ArcName = const_cast<char *>(source.fileSystemRepresentation);
    Session session{RAROpenArchiveEx(&options)};
    if (!session.archive) return reject(options.OpenResult, failure);

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (;;) {
        @autoreleasepool {
            if (cancellation.cancelled) return reject(-100, failure);
            RARHeaderDataEx item = {};
            int state = RARReadHeaderEx(session.archive, &item);
            if (state == ERAR_END_ARCHIVE) return names;
            if (state != ERAR_SUCCESS) return reject(state, failure);
            if (item.Flags & RHDF_ENCRYPTED) return reject(ERAR_MISSING_PASSWORD, failure);
            NSString *relative = entryPath(item);
            if (!relative) return reject(ERAR_BAD_DATA, failure);
            NSString *file = [folder stringByAppendingPathComponent:relative];
            BOOL directory = (item.Flags & RHDF_DIRECTORY) != 0;
            NSString *key = relative.precomposedStringWithCanonicalMapping.lowercaseString;
            if ([seen containsObject:key] || ([fm fileExistsAtPath:file] && !directory))
                return reject(ERAR_BAD_DATA, failure);
            if (seen.count >= 50000) return reject(-101, failure);
            [seen addObject:key];
            const uint64_t size = (uint64_t(item.UnpSizeHigh) << 32) | item.UnpSize;
            if (size > budget.remaining || size > 8ull * 1024 * MiB ||
                (!directory && !hasSpace(folder, size))) return reject(-101, failure);
            budget.entry = size;
            NSString *parent = directory ? file : file.stringByDeletingLastPathComponent;
            if (![fm createDirectoryAtPath:parent withIntermediateDirectories:YES
                                attributes:nil error:failure]) return nil;
            NSMutableData *target = [[file dataUsingEncoding:NSUTF32LittleEndianStringEncoding] mutableCopy];
            if (!target) return reject(ERAR_ECREATE, failure);
            [target increaseLengthBy:sizeof(wchar_t)];
            state = RARProcessFileW(session.archive, directory ? RAR_SKIP : RAR_EXTRACT,
                                    nullptr, static_cast<wchar_t *>(target.mutableBytes));
            if (cancellation.cancelled) return reject(-100, failure);
            if (budget.stopped) return reject(-101, failure);
            if (state != ERAR_SUCCESS) return reject(state, failure);
            if (!directory) {
                NSDictionary *attrs = [fm attributesOfItemAtPath:file error:failure];
                if (!attrs) return nil;
                if (![attrs[NSFileType] isEqual:NSFileTypeRegular] ||
                    [attrs[NSFileSize] unsignedLongLongValue] != size || budget.entry != 0)
                    return reject(ERAR_BAD_DATA, failure);
                [names addObject:relative];
            }
        }
    }
}
@end
