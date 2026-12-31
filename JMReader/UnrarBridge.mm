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
    return parts.count ? [parts componentsJoinedByString:@"/"] : nil;
}

NSArray<NSString *> *reject(int code, NSError **outError) {
    NSString *description = [NSString stringWithFormat:@"无法解压 RAR（%d）", code];
    if (code == ERAR_MISSING_PASSWORD || code == ERAR_BAD_PASSWORD)
        description = @"暂不支持加密 RAR";
    if (outError) *outError = [NSError errorWithDomain:@"UnrarBridge" code:code
        userInfo:@{NSLocalizedDescriptionKey:description}];
    return nil;
}
}

@implementation UnrarBridge
+ (NSArray<NSString *> *)extractArchiveAtPath:(NSString *)source
                                  toDirectory:(NSString *)folder
                                        error:(NSError **)failure {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *prior = [fm contentsOfDirectoryAtPath:folder error:failure];
    if (!prior) return nil;
    if (prior.count) return reject(ERAR_ECREATE, failure);

    RAROpenArchiveDataEx options = {};
    options.OpenMode = RAR_OM_EXTRACT;
    options.Callback = [](UINT event, LPARAM, LPARAM, LPARAM) -> int {
        if (event == UCM_NEEDPASSWORD || event == UCM_NEEDPASSWORDW) return -1;
        return 0;
    };
    options.ArcName = const_cast<char *>(source.fileSystemRepresentation);
    Session session{RAROpenArchiveEx(&options)};
    if (!session.archive) return reject(options.OpenResult, failure);

    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (;;) {
        RARHeaderDataEx item = {};
        int state = RARReadHeaderEx(session.archive, &item);
        if (state == ERAR_END_ARCHIVE) return names;
        if (state != ERAR_SUCCESS) return reject(state, failure);
        if (item.Flags & RHDF_ENCRYPTED) return reject(ERAR_MISSING_PASSWORD, failure);
        NSString *relative = entryPath(item);
        if (!relative) return reject(ERAR_BAD_DATA, failure);
        NSString *file = [folder stringByAppendingPathComponent:relative];
        BOOL directory = (item.Flags & RHDF_DIRECTORY) != 0;
        NSString *parent = directory ? file : file.stringByDeletingLastPathComponent;
        if (![fm createDirectoryAtPath:parent withIntermediateDirectories:YES
                            attributes:nil error:failure]) return nil;
        NSMutableData *target = [[file dataUsingEncoding:NSUTF32LittleEndianStringEncoding] mutableCopy];
        if (!target) return reject(ERAR_ECREATE, failure);
        [target increaseLengthBy:sizeof(wchar_t)];
        state = RARProcessFileW(session.archive, directory ? RAR_SKIP : RAR_EXTRACT,
                                nullptr, static_cast<wchar_t *>(target.mutableBytes));
        if (state != ERAR_SUCCESS) return reject(state, failure);
        if (!directory) [names addObject:relative];
    }
}
@end
