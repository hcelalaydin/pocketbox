//
//  PBRuntime.m
//  Pocketbox
//
//  Boot sequence and terminal plumbing adapted from ios-linuxkit / iSH
//  (app/AppDelegate.m, app/Terminal.m, app/Roots.m), GPLv3.
//
//  Threading model
//  ---------------
//  * Every host-initiated call into the kernel (boot, spawn, guest file writes)
//    runs on `kernelQueue`, which sets the thread-local `current` task for the
//    duration of the call and clears it afterwards.
//  * Terminal input, resize and teardown run on one serial `ioQueue`, never on
//    the main thread. The main thread therefore never waits on a tty lock, which
//    is what lets the output path apply back-pressure safely.
//  * Output is buffered per channel and handed to the delegate on the main
//    thread in coalesced batches. Writers block (with a timeout loop) when more
//    than kMaxPendingOutput bytes are waiting, so a chatty process cannot
//    exhaust memory while the UI catches up.
//
//  SPDX-License-Identifier: GPL-3.0-or-later
//

#import "PBRuntime.h"
#import <UIKit/UIKit.h>

#include <resolv.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <mach/mach.h>
#include <os/proc.h>
#include <sys/resource.h>
#include <errno.h>
#include <sys/sysctl.h>

#include "kernel/init.h"
#include "kernel/calls.h"
#include "kernel/task.h"
#include "kernel/signal.h"
#include "kernel/fs.h"
#include "fs/dyndev.h"
#include "fs/devices.h"
#include "fs/fake-db.h"
#include "fs/path.h"
#include "fs/tty.h"
#include "fs/fd.h"
#include "fs/real.h"
#include "tools/fakefs.h"
#include "debug.h"

extern struct dev_ops clipboard_dev;
extern const char *proc_ish_version;
extern const char *uname_hostname_override;

NSErrorDomain const PBRuntimeErrorDomain = @"PBRuntimeErrorDomain";

static const NSUInteger kMaxPendingOutput = 1 << 20;   // 1 MiB waiting for the UI
static const NSUInteger kMaxBacklog = 512 * 1024;      // replayed to a late delegate

static NSError *PBError(PBRuntimeErrorCode code, NSString *message) {
    return [NSError errorWithDomain:PBRuntimeErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

static NSURL *FatalMessageURL(void) {
    NSURL *dir = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    [NSFileManager.defaultManager createDirectoryAtURL:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir URLByAppendingPathComponent:@"last-kernel-fatal.txt"];
}

#pragma mark - Channel

@interface PBTerminalChannel () {
    NSCondition *_outputCondition;
    NSMutableData *_pending;
    NSMutableData *_backlog;
    BOOL _flushScheduled;
    BOOL _closed;
}
@property (nonatomic) struct tty *tty;
@property (readwrite) int pid;
@property (readwrite) int ptyNumber;
@property (readwrite) BOOL exited;
@property (readwrite) int exitCode;
@property (nonatomic) BOOL isConsole;
@end

@interface PBRuntime ()
@property (readwrite) BOOL booted;
@property (readwrite, nullable) NSDate *bootDate;
@property (readwrite) BOOL rootSwapCommitted;
@property (readwrite, copy, nullable) NSString *projectsMountWarning;
@property (copy, nullable) NSString *mountedRootPath;
@property (nonatomic) dispatch_queue_t kernelQueue;
@property (nonatomic) dispatch_queue_t ioQueue;
@property (nonatomic) NSMapTable<NSNumber *, PBTerminalChannel *> *channelsByPid;
@property (nonatomic, nullable) PBTerminalChannel *consoleChannel;
@property (nonatomic) NSMutableString *consoleBuffer;
- (void)appendConsole:(NSData *)data;
@end

// The channel that the next pty_open_fake() should attach to. Only touched on
// kernelQueue (spawn) and inside the driver init callback that it triggers.
static PBTerminalChannel *pendingChannel;

@implementation PBTerminalChannel

- (instancetype)init {
    if (self = [super init]) {
        _outputCondition = [NSCondition new];
        _pending = [NSMutableData new];
        _backlog = [NSMutableData new];
    }
    return self;
}

- (void)setDelegate:(id<PBTerminalChannelDelegate>)delegate {
    NSAssert(NSThread.isMainThread, @"delegate must be set on the main thread");
    _delegate = delegate;
    if (delegate == nil)
        return;
    NSData *replay = nil;
    [_outputCondition lock];
    if (_backlog.length) {
        replay = [_backlog copy];
        [_backlog setLength:0];
    }
    [_outputCondition unlock];
    if (replay.length)
        [delegate channel:self didReceiveOutput:replay];
    if (self.exited)
        [delegate channel:self processDidExitWithCode:self.exitCode];
}

// Guest tty writes arrive with the tty lock held on a guest thread.
- (int)writeOutput:(const void *)buf length:(size_t)len {
    [_outputCondition lock];
    if (!NSThread.isMainThread) {
        while (_pending.length > kMaxPendingOutput && !_closed) {
            [_outputCondition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.25]];
        }
    }
    [_pending appendBytes:buf length:len];
    BOOL schedule = !_flushScheduled;
    _flushScheduled = YES;
    [_outputCondition unlock];
    if (schedule) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self flushOutput]; });
    }
    return (int) len;
}

- (void)flushOutput {
    [_outputCondition lock];
    NSData *data = _pending;
    _pending = [NSMutableData new];
    _flushScheduled = NO;
    [_outputCondition broadcast];
    id<PBTerminalChannelDelegate> delegate = _delegate;
    if (delegate == nil && data.length) {
        [_backlog appendData:data];
        if (_backlog.length > kMaxBacklog)
            [_backlog replaceBytesInRange:NSMakeRange(0, _backlog.length - kMaxBacklog) withBytes:NULL length:0];
    }
    [_outputCondition unlock];
    if (self.isConsole) {
        [PBRuntime.shared appendConsole:data];
        return;
    }
    if (delegate && data.length)
        [delegate channel:self didReceiveOutput:data];
}

- (void)sendInput:(NSData *)data {
    if (data.length == 0)
        return;
    NSData *copy = [data copy];
    dispatch_async(PBRuntime.shared.ioQueue, ^{
        struct tty *tty = self.tty;
        if (tty == NULL || self->_closed)
            return;
        const char *bytes = copy.bytes;
        size_t remaining = copy.length;
        // tty_input accepts everything in raw mode; in canonical mode it can
        // stop at a full line buffer, so feed it until it is consumed.
        int guard = 0;
        while (remaining > 0 && guard++ < 10000) {
            ssize_t done = tty_input(tty, bytes, remaining, false);
            if (done < 0)
                break;
            if (done == 0) {
                usleep(2000);
                continue;
            }
            bytes += done;
            remaining -= (size_t) done;
        }
    });
}

- (void)resizeToColumns:(int)columns rows:(int)rows {
    if (columns <= 0 || rows <= 0)
        return;
    dispatch_async(PBRuntime.shared.ioQueue, ^{
        struct tty *tty = self.tty;
        if (tty == NULL || self->_closed)
            return;
        lock(&tty->lock);
        tty_set_winsize(tty, (struct winsize_) {.col = (word_t) columns, .row = (word_t) rows});
        unlock(&tty->lock);
    });
}

- (void)signalForeground:(int)signal {
    dispatch_async(PBRuntime.shared.ioQueue, ^{
        struct tty *tty = self.tty;
        if (tty == NULL || self->_closed)
            return;
        lock(&tty->lock);
        pid_t_ group = tty->fg_group;
        unlock(&tty->lock);
        if (group > 0)
            send_group_signal(group, signal, SIGINFO_NIL);
    });
}

- (void)close {
    dispatch_async(PBRuntime.shared.ioQueue, ^{
        if (self->_closed)
            return;
        [self->_outputCondition lock];
        self->_closed = YES;
        [self->_outputCondition broadcast];
        [self->_outputCondition unlock];
        struct tty *tty = self.tty;
        if (tty == NULL)
            return;
        lock(&tty->lock);
        tty_hangup(tty);
        unlock(&tty->lock);
        // Drop the reference this channel has held since spawn. The driver's
        // cleanup callback runs when the last guest fd closes too.
        tty_release(tty);
    });
}

- (void)markExited:(int)code {
    self.exitCode = code;
    self.exited = YES;
    // Deliver remaining output first so the exit banner comes after it.
    [self flushOutput];
    [self.delegate channel:self processDidExitWithCode:code];
}

@end

#pragma mark - TTY driver

static int pb_tty_init(struct tty *tty) {
    PBTerminalChannel *channel = pendingChannel;
    pendingChannel = nil;
    if (channel == nil) {
        channel = [PBTerminalChannel new];
        channel.isConsole = YES;
        PBRuntime.shared.consoleChannel = channel;
    }
    channel.tty = tty;
    channel.ptyNumber = tty->num;
    tty->data = (void *) CFBridgingRetain(channel);
    return 0;
}

static int pb_tty_write(struct tty *tty, const void *buf, size_t len, bool blocking) {
    PBTerminalChannel *channel = (__bridge PBTerminalChannel *) tty->data;
    if (channel == nil)
        return (int) len;
    return [channel writeOutput:buf length:len];
}

static void pb_tty_cleanup(struct tty *tty) {
    PBTerminalChannel *channel = CFBridgingRelease(tty->data);
    tty->data = NULL;
    channel.tty = NULL;
}

static struct tty_driver_ops pb_tty_ops = {
    .init = pb_tty_init,
    .write = pb_tty_write,
    .cleanup = pb_tty_cleanup,
};
DEFINE_TTY_DRIVER(pb_console_driver, &pb_tty_ops, TTY_CONSOLE_MAJOR, 64);
static struct tty_driver pb_pty_driver = {.ops = &pb_tty_ops};

#pragma mark - Kernel hooks

static void pb_exit_hook(struct task *task, int code) {
    // Called with pids_lock held for init and init's direct children only.
    if (task->parent != NULL && task->parent->parent != NULL)
        return;
    pid_t pid = task->pid;
    dispatch_async(dispatch_get_main_queue(), ^{
        PBTerminalChannel *channel = [PBRuntime.shared.channelsByPid objectForKey:@(pid)];
        if (channel) {
            [PBRuntime.shared.channelsByPid removeObjectForKey:@(pid)];
            [channel markExited:code];
            [channel close];
        }
        [NSNotificationCenter.defaultCenter postNotificationName:@"PBGuestProcessExited"
                                                          object:nil
                                                        userInfo:@{@"pid": @(pid), @"code": @(code)}];
    });
}

static void pb_die_handler(const char *msg) {
    NSString *message = [NSString stringWithUTF8String:msg] ?: @"unknown kernel failure";
    NSLog(@"POCKETBOX_KERNEL_FATAL: %@", message);
    [message writeToURL:FatalMessageURL() atomically:YES encoding:NSUTF8StringEncoding error:nil];
    abort();
}

static void pb_progress_trampoline(void *cookie, double progress, const char *message, bool *cancel_out) {
    void (^block)(double, NSString *) = (__bridge void (^)(double, NSString *)) cookie;
    if (block)
        block(progress, message ? [NSString stringWithUTF8String:message] ?: @"" : @"");
    *cancel_out = false;
}

#pragma mark - Model objects

@interface PBGuestProcess ()
@property (readwrite) int pid;
@property (readwrite) int parentPid;
@property (readwrite, copy) NSString *name;
@property (readwrite) BOOL zombie;
@end
@implementation PBGuestProcess
@end

@interface PBListeningSocket ()
@property (readwrite) int port;
@property (readwrite, copy) NSString *address;
@property (readwrite) BOOL ipv6;
@property (readwrite) BOOL allInterfaces;
@end
@implementation PBListeningSocket
@end

@implementation PBBootConfiguration
- (instancetype)init {
    if (self = [super init]) {
        _projectsMountPoint = @"/root/projects";
        _extraMounts = @{};
        _hostname = @"pocketbox";
        _versionString = @"Pocketbox";
        _files = @{};
        _fileModes = @{};
        _firstProcessCommand = @[@"/sbin/init"];
    }
    return self;
}
@end

#pragma mark - Runtime

@implementation PBRuntime

+ (instancetype)shared {
    static PBRuntime *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [PBRuntime new]; });
    return shared;
}

- (instancetype)init {
    if (self = [super init]) {
        _kernelQueue = dispatch_queue_create("dev.pocketbox.kernel", DISPATCH_QUEUE_SERIAL);
        _ioQueue = dispatch_queue_create("dev.pocketbox.tty-io", DISPATCH_QUEUE_SERIAL);
        _channelsByPid = [NSMapTable strongToStrongObjectsMapTable];
        _consoleBuffer = [NSMutableString new];
    }
    return self;
}

- (NSString *)consoleLog {
    return [self.consoleBuffer copy];
}

- (void)appendConsole:(NSData *)data {
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    if (!text)
        return;
    [self.consoleBuffer appendString:text];
    if (self.consoleBuffer.length > 64 * 1024)
        [self.consoleBuffer deleteCharactersInRange:NSMakeRange(0, self.consoleBuffer.length - 64 * 1024)];
}

#pragma mark Root filesystems

static NSURL *PBRootSwapJournal(NSURL *root) {
    return [root.URLByDeletingLastPathComponent
            URLByAppendingPathComponent:[@".swap-" stringByAppendingString:root.lastPathComponent]];
}

static NSURL *PBRootSwapDirectory(NSURL *root, NSString *prefix, NSUUID *identifier) {
    return [root.URLByDeletingLastPathComponent URLByAppendingPathComponent:
            [prefix stringByAppendingString:identifier.UUIDString] isDirectory:YES];
}

static NSUUID *PBReadRootSwap(NSURL *journal, NSError **error) {
    NSString *value = [NSString stringWithContentsOfURL:journal encoding:NSUTF8StringEncoding error:error];
    if (!value)
        return nil;
    NSUUID *identifier = [[NSUUID alloc] initWithUUIDString:value];
    if (!identifier && error)
        *error = PBError(PBRuntimeErrorImportFailed, @"Could not read the Linux system replacement record.");
    return identifier;
}

static void PBRemoveRootArtifact(NSURL *url) {
    NSError *error = nil;
    if ([NSFileManager.defaultManager fileExistsAtPath:url.path] &&
        ![NSFileManager.defaultManager removeItemAtURL:url error:&error])
        NSLog(@"Pocketbox: could not remove %@: %@", url.lastPathComponent, error);
}

static BOOL PBIsPreviousRoot(NSURL *url) {
    BOOL isDirectory = NO;
    return [NSFileManager.defaultManager fileExistsAtPath:[url URLByAppendingPathComponent:@"meta.db"].path isDirectory:&isDirectory] &&
        !isDirectory &&
        [NSFileManager.defaultManager fileExistsAtPath:[url URLByAppendingPathComponent:@"data"].path isDirectory:&isDirectory] &&
        isDirectory;
}

- (BOOL)recoverRootDirectory:(NSURL *)directory error:(NSError **)error {
    if ([self.mountedRootPath isEqualToString:directory.path.stringByStandardizingPath]) {
        if (error)
            *error = PBError(PBRuntimeErrorBootFailed, @"Close and reopen Pocketbox to restart Linux.");
        return NO;
    }
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *parent = directory.URLByDeletingLastPathComponent;
    if (![fm createDirectoryAtURL:parent withIntermediateDirectories:YES attributes:nil error:error])
        return NO;

    NSURL *journal = PBRootSwapJournal(directory);
    if ([fm fileExistsAtPath:journal.path]) {
        NSUUID *identifier = PBReadRootSwap(journal, error);
        if (!identifier)
            return NO;
        NSURL *previous = PBRootSwapDirectory(directory, @".previous-", identifier);
        NSURL *staging = PBRootSwapDirectory(directory, @".import-", identifier);
        if ([fm fileExistsAtPath:previous.path]) {
            // Move the interrupted replacement aside before restoring the old
            // root so a second interruption is recoverable.
            if ([fm fileExistsAtPath:directory.path] &&
                ![fm moveItemAtURL:directory toURL:staging error:error])
                return NO;
            if (![fm moveItemAtURL:previous toURL:directory error:error])
                return NO;
        }
        if (![fm removeItemAtURL:journal error:error])
            return NO;
    }

    NSArray<NSURL *> *entries = [fm contentsOfDirectoryAtURL:parent
                                includingPropertiesForKeys:@[NSURLCreationDateKey] options:0 error:error];
    if (!entries)
        return NO;

    // Earlier versions could leave an unrecorded backup between the two
    // renames. If the live root is missing, recover the latest usable backup.
    if (![fm fileExistsAtPath:directory.path]) {
        NSURL *latest = nil;
        NSDate *latestDate = NSDate.distantPast;
        BOOL foundPrevious = NO;
        for (NSURL *entry in entries) {
            if (![entry.lastPathComponent hasPrefix:@".previous-"] ||
                ![[NSUUID alloc] initWithUUIDString:[entry.lastPathComponent substringFromIndex:@".previous-".length]])
                continue;
            foundPrevious = YES;
            if (!PBIsPreviousRoot(entry))
                continue;
            NSDate *created = nil;
            [entry getResourceValue:&created forKey:NSURLCreationDateKey error:nil];
            if (!latest || [created compare:latestDate] == NSOrderedDescending) {
                latest = entry;
                latestDate = created ?: NSDate.distantPast;
            }
        }
        if (foundPrevious && !latest)
            NSLog(@"Pocketbox: no usable previous Linux system; using the bundled image.");
        if (latest && ![fm moveItemAtURL:latest toURL:directory error:error])
            return NO;
    }

    for (NSURL *entry in entries) {
        if ([entry.lastPathComponent hasPrefix:@".import-"] &&
            [[NSUUID alloc] initWithUUIDString:[entry.lastPathComponent substringFromIndex:@".import-".length]])
            PBRemoveRootArtifact(entry);
    }
    return YES;
}

static BOOL PBCommitRootSwap(NSURL *directory, NSURL **obsoleteRoot) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *journal = PBRootSwapJournal(directory);
    if (![fm fileExistsAtPath:journal.path])
        return YES;
    NSError *error = nil;
    NSUUID *identifier = PBReadRootSwap(journal, &error);
    if (identifier) {
        NSURL *previous = PBRootSwapDirectory(directory, @".previous-", identifier);
        NSURL *staging = PBRootSwapDirectory(directory, @".import-", identifier);
        // This rename commits the replacement atomically before deleting
        // any of the old root. Recovery treats staging as disposable.
        if (![fm fileExistsAtPath:previous.path] || [fm moveItemAtURL:previous toURL:staging error:&error]) {
            PBRemoveRootArtifact(journal);
            *obsoleteRoot = staging;
            return YES;
        }
    }
    NSLog(@"Pocketbox: could not finish Linux system replacement: %@", error);
    return NO;
}

static BOOL PBReadGuestMode(sqlite3_stmt *query, NSString *path, uint32_t *mode) {
    sqlite3_reset(query);
    if (sqlite3_bind_blob(query, 1, path.UTF8String, (int)[path lengthOfBytesUsingEncoding:NSUTF8StringEncoding],
                          SQLITE_TRANSIENT) != SQLITE_OK ||
        sqlite3_step(query) != SQLITE_ROW ||
        sqlite3_column_bytes(query, 0) != sizeof(struct ish_stat))
        return NO;
    struct ish_stat stat;
    memcpy(&stat, sqlite3_column_blob(query, 0), sizeof(stat));
    *mode = stat.mode;
    return YES;
}

static BOOL PBStagedRootHasInit(NSURL *directory) {
    // Fakefs stores guest symlinks as regular host files containing the target.
    // Use its metadata and resolve absolute targets inside the staged guest.
    NSURL *dbURL = [directory URLByAppendingPathComponent:@"meta.db"];
    NSURL *data = [directory URLByAppendingPathComponent:@"data" isDirectory:YES];
    sqlite3 *db = NULL;
    sqlite3_stmt *query = NULL;
    BOOL valid = NO;
    if (sqlite3_open_v2(dbURL.fileSystemRepresentation, &db, SQLITE_OPEN_READONLY, NULL) == SQLITE_OK &&
        sqlite3_prepare_v2(db, "select stat from paths join stats using (inode) where path = ?",
                           -1, &query, NULL) == SQLITE_OK) {
        NSMutableArray<NSString *> *remaining = [@[@"sbin", @"init"] mutableCopy];
        NSMutableArray<NSString *> *resolved = [NSMutableArray new];
        unsigned links = 0;
        while (remaining.count > 0) {
            NSString *component = remaining.firstObject;
            [remaining removeObjectAtIndex:0];
            if (component.length == 0 || [component isEqualToString:@"."])
                continue;
            if ([component isEqualToString:@".."]) {
                [resolved removeLastObject];
                continue;
            }
            [resolved addObject:component];
            NSString *path = [@"/" stringByAppendingString:[resolved componentsJoinedByString:@"/"]];
            uint32_t mode;
            if ([path lengthOfBytesUsingEncoding:NSUTF8StringEncoding] >= MAX_PATH || !PBReadGuestMode(query, path, &mode))
                break;
            if (S_ISDIR(mode))
                continue;
            NSURL *file = [data URLByAppendingPathComponent:[path substringFromIndex:1]];
            struct stat hostStat;
            if (lstat(file.fileSystemRepresentation, &hostStat) != 0 || !S_ISREG(hostStat.st_mode) || hostStat.st_size == 0)
                break;
            if (S_ISLNK(mode)) {
                if (++links > 40 || hostStat.st_size >= MAX_PATH)
                    break;
                NSData *targetBytes = [NSData dataWithContentsOfURL:file options:0 error:nil];
                if (!targetBytes.length || memchr(targetBytes.bytes, '\0', targetBytes.length))
                    break;
                NSString *target = [[NSString alloc] initWithData:targetBytes encoding:NSUTF8StringEncoding];
                if (!target.length)
                    break;
                [resolved removeLastObject];
                if ([target hasPrefix:@"/"])
                    [resolved removeAllObjects];
                NSArray<NSString *> *components = [target componentsSeparatedByString:@"/"];
                [remaining insertObjects:components atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, components.count)]];
                continue;
            }
            valid = remaining.count == 0 && S_ISREG(mode) && (mode & 0111) != 0;
            break;
        }
    }
    sqlite3_finalize(query);
    sqlite3_close(db);
    return valid;
}

- (BOOL)importRootArchive:(NSURL *)archive toDirectory:(NSURL *)directory
                 progress:(void (^)(double, NSString *))progress error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSURL *journal = PBRootSwapJournal(directory);
    if ([self.mountedRootPath isEqualToString:directory.path.stringByStandardizingPath] || [fm fileExistsAtPath:journal.path]) {
        if (error)
            *error = PBError(PBRuntimeErrorImportFailed, @"Close and reopen Pocketbox before replacing the Linux system.");
        return NO;
    }
    NSUUID *identifier = NSUUID.UUID;
    NSURL *staging = PBRootSwapDirectory(directory, @".import-", identifier);
    NSURL *previous = PBRootSwapDirectory(directory, @".previous-", identifier);
    if (![fm createDirectoryAtURL:staging.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error])
        return NO;
    struct fakefsify_error err = {0};
    struct progress p = {.cookie = (__bridge void *) progress, .callback = pb_progress_trampoline};
    if (!fakefs_import(archive.fileSystemRepresentation, staging.fileSystemRepresentation, &err, p)) {
        NSString *message = (err.message ? [NSString stringWithUTF8String:err.message] : nil) ?: @"unknown error";
        free(err.message);
        PBRemoveRootArtifact(staging);
        if (error)
            *error = PBError(PBRuntimeErrorImportFailed, [NSString stringWithFormat:@"Could not unpack the Linux system: %@ (line %d)", message, err.line]);
        return NO;
    }
    if (!PBStagedRootHasInit(staging)) {
        PBRemoveRootArtifact(staging);
        if (error)
            *error = PBError(PBRuntimeErrorImportFailed, @"The Linux archive has no executable /sbin/init.");
        return NO;
    }

    // Record both rename destinations before changing the live directory.
    if (![identifier.UUIDString writeToURL:journal atomically:YES encoding:NSUTF8StringEncoding error:error]) {
        PBRemoveRootArtifact(staging);
        return NO;
    }
    BOOL hasPrevious = [fm fileExistsAtPath:directory.path];
    if (hasPrevious && ![fm moveItemAtURL:directory toURL:previous error:error]) {
        PBRemoveRootArtifact(journal);
        PBRemoveRootArtifact(staging);
        return NO;
    }
    if (![fm moveItemAtURL:staging toURL:directory error:error]) {
        // Preserve the record if immediate rollback fails so startup can retry.
        if (!hasPrevious || [fm moveItemAtURL:previous toURL:directory error:nil]) {
            PBRemoveRootArtifact(journal);
            PBRemoveRootArtifact(staging);
        }
        return NO;
    }
    return YES;
}

- (BOOL)exportRootDirectory:(NSURL *)directory toArchive:(NSURL *)archive
                   progress:(void (^)(double, NSString *))progress error:(NSError **)error {
    // The exporter truncates its output path. Reserve a new file first and
    // only clean up a path this call created.
    int fd = open(archive.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL, 0600);
    if (fd < 0) {
        if (error)
            *error = PBError(PBRuntimeErrorExportFailed, @"Could not create the snapshot staging file.");
        return NO;
    }
    close(fd);
    struct fakefsify_error err = {0};
    struct progress p = {.cookie = (__bridge void *) progress, .callback = pb_progress_trampoline};
    if (!fakefs_export(directory.fileSystemRepresentation, archive.fileSystemRepresentation, &err, p)) {
        NSString *message = (err.message ? [NSString stringWithUTF8String:err.message] : nil) ?: @"unknown error";
        free(err.message);
        PBRemoveRootArtifact(archive);
        if (error)
            *error = PBError(PBRuntimeErrorExportFailed, [NSString stringWithFormat:@"Could not export the Linux system: %@", message]);
        return NO;
    }
    return YES;
}

#pragma mark Boot

static int mkdir_p(const char *path) {
    char buf[MAX_PATH];
    strlcpy(buf, path, sizeof(buf));
    for (char *p = buf + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            generic_mkdirat(AT_PWD, buf, 0755);
            *p = '/';
        }
    }
    int err = generic_mkdirat(AT_PWD, buf, 0755);
    return err == _EEXIST ? 0 : err;
}

static int write_guest_file(const char *path, NSData *contents, int mode, int openFlags) {
    char parent[MAX_PATH];
    strlcpy(parent, path, sizeof(parent));
    char *slash = strrchr(parent, '/');
    if (slash && slash != parent) {
        *slash = '\0';
        mkdir_p(parent);
    }
    struct fd *fd = generic_open(path, O_WRONLY_ | O_CREAT_ | openFlags, mode);
    if (IS_ERR(fd))
        return (int) PTR_ERR(fd);
    const char *bytes = contents.bytes;
    size_t remaining = contents.length;
    int err = 0;
    while (remaining > 0) {
        ssize_t written = fd->ops->write(fd, bytes, remaining);
        if (written <= 0) {
            err = written < 0 ? (int) written : _EIO;
            break;
        }
        bytes += written;
        remaining -= (size_t) written;
    }
    fd_close(fd);
    if (err == 0)
        generic_setattrat(AT_PWD, path, (struct attr) {.type = attr_mode, .mode = (mode_t_) mode},
                          !(openFlags & O_NOFOLLOW_));
    return err;
}

static void write_projects_warning(NSString *mountPoint, NSString *warning) {
    struct statbuf stat;
    if (generic_statat(AT_PWD, mountPoint.fileSystemRepresentation, &stat, false) < 0 || !S_ISDIR(stat.mode))
        return;

    NSString *path = [mountPoint stringByAppendingPathComponent:@"README-Pocketbox-Projects-Unavailable.txt"];
    NSData *contents = [[warning stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    int err = write_guest_file(path.fileSystemRepresentation, contents, 0644, O_EXCL_ | O_NOFOLLOW_);
    if (err < 0 && err != _EEXIST)
        NSLog(@"Pocketbox: could not write the Projects warning (%d)", err);
}

static NSString *pack_args(NSArray<NSString *> *items, char *out, size_t size, NSString *label) {
    size_t used = 0;
    for (NSString *item in items) {
        NSUInteger length = [item lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
        // Reserve one terminator per item and one for the complete list.
        if (length >= size - used - 1)
            return [NSString stringWithFormat:@"%@ exceed the %zu-byte limit.", label, size];
        const char *bytes = item.UTF8String;
        if (!bytes || memchr(bytes, '\0', length))
            return [NSString stringWithFormat:@"%@ contain invalid text.", label];
        memcpy(out + used, bytes, length);
        used += length;
        out[used++] = '\0';
    }
    out[used] = '\0';
    return nil;
}

static NSData *PBHostnameBytes(NSString *hostname) {
    const char *bytes = hostname.UTF8String;
    NSUInteger length = [hostname lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    if (!bytes || length == 0 || length >= UNAME_LENGTH || memchr(bytes, '\0', length) ||
        memchr(bytes, '\n', length) || memchr(bytes, '\r', length))
        return nil;
    return [NSData dataWithBytes:bytes length:length + 1];
}

static void PBPublishHostname(NSData *hostname) {
    // Writers run on the kernel queue, but guest threads can still hold old
    // pointers. Keep every published string immutable and alive until exit.
    static NSMutableSet<NSData *> *publishedHostnames;
    if (!publishedHostnames)
        publishedHostnames = [NSMutableSet new];
    NSData *published = [publishedHostnames member:hostname];
    if (!published) {
        [publishedHostnames addObject:hostname];
        published = hostname;
    }
    __atomic_store_n(&uname_hostname_override, (const char *)published.bytes, __ATOMIC_RELEASE);
}

- (BOOL)bootWithConfiguration:(PBBootConfiguration *)config error:(NSError **)error {
    NSAssert(!NSThread.isMainThread, @"boot off the main thread");
    char packedArguments[4096];
    NSString *argumentError = config.firstProcessCommand.firstObject.length
        ? pack_args(config.firstProcessCommand, packedArguments, sizeof(packedArguments), @"Init arguments")
        : @"The Linux init command is empty.";
    if (argumentError) {
        if (error)
            *error = PBError(PBRuntimeErrorBootFailed, argumentError);
        return NO;
    }
    const char *argv = packedArguments;
    __block NSURL *obsoleteRoot = nil;
    __block int err = 0;
    __block NSString *stage = @"";
    __block BOOL requiresRelaunch = NO;
    dispatch_sync(self.kernelQueue, ^{
        if (self.booted)
            return;
        if (self.mountedRootPath) {
            requiresRelaunch = YES;
            return;
        }
        // Read-only route netlink (ip addr / ip link) backed by the host's interfaces.
        setenv("ISH_NETLINK_STUB", "1", 1);

        stage = @"mounting the root filesystem";
        NSURL *data = [config.rootDirectory URLByAppendingPathComponent:@"data"];
        err = mount_root(&fakefs, data.fileSystemRepresentation);
        if (err < 0) return;
        self.mountedRootPath = config.rootDirectory.path.stringByStandardizingPath;
        proc_ish_version = strdup(config.versionString.UTF8String);
        PBPublishHostname(PBHostnameBytes(config.hostname) ?: PBHostnameBytes(@"pocketbox"));

        stage = @"creating the first process";
        err = become_first_process();
        if (err < 0) {
            // The upstream constructor can leave a partially built task in TLS.
            current = NULL;
            return;
        }

        static const struct { const char *path; int major, minor; } nodes[] = {
            {"/dev/tty1", TTY_CONSOLE_MAJOR, 1}, {"/dev/tty2", TTY_CONSOLE_MAJOR, 2},
            {"/dev/tty", TTY_ALTERNATE_MAJOR, DEV_TTY_MINOR},
            {"/dev/console", TTY_ALTERNATE_MAJOR, DEV_CONSOLE_MINOR},
            {"/dev/ptmx", TTY_ALTERNATE_MAJOR, DEV_PTMX_MINOR},
            {"/dev/null", MEM_MAJOR, DEV_NULL_MINOR}, {"/dev/zero", MEM_MAJOR, DEV_ZERO_MINOR},
            {"/dev/full", MEM_MAJOR, DEV_FULL_MINOR}, {"/dev/random", MEM_MAJOR, DEV_RANDOM_MINOR},
            {"/dev/urandom", MEM_MAJOR, DEV_URANDOM_MINOR},
        };
        for (size_t i = 0; i < sizeof(nodes) / sizeof(nodes[0]); i++)
            generic_mknodat(AT_PWD, nodes[i].path, S_IFCHR | 0666, dev_make(nodes[i].major, nodes[i].minor));
        generic_mkdirat(AT_PWD, "/dev/pts", 0755);
        generic_mkdirat(AT_PWD, "/mnt", 0755);
        generic_setattrat(AT_PWD, "/", (struct attr) {.type = attr_mode, .mode = 0755}, false);

        if (dyn_dev_register(&clipboard_dev, DEV_CHAR, DYN_DEV_MAJOR, DEV_CLIPBOARD_MINOR) == 0)
            generic_mknodat(AT_PWD, "/dev/clipboard", S_IFCHR | 0666, dev_make(DYN_DEV_MAJOR, DEV_CLIPBOARD_MINOR));

        stage = @"mounting /proc and /dev/pts";
        do_mount(&procfs, "proc", "/proc", "", 0);
        do_mount(&devptsfs, "devpts", "/dev/pts", "", 0);

        stage = @"installing Pocketbox files";
        for (NSString *path in config.files) {
            NSNumber *mode = config.fileModes[path] ?: @0644;
            int fileErr = write_guest_file(path.fileSystemRepresentation, config.files[path], mode.intValue, O_TRUNC_);
            if (fileErr < 0)
                NSLog(@"Pocketbox: could not write %@ (%d)", path, fileErr);
        }

        if (config.projectsDirectory) {
            stage = @"mounting your projects folder";
            NSString *point = config.projectsMountPoint;
            int mountErr = mkdir_p(point.fileSystemRepresentation);
            if (mountErr >= 0)
                mountErr = do_mount(&realfs, config.projectsDirectory.fileSystemRepresentation,
                                    point.fileSystemRepresentation, "", 0);
            if (mountErr < 0) {
                NSLog(@"Pocketbox: projects mount failed (%d)", mountErr);
                NSString *warning = @"Linux could not connect to the Projects folder in Files. "
                                     @"Work saved to ~/projects stays inside Linux and is erased on reset. "
                                     @"Close Pocketbox from the app switcher and reopen it to retry.";
                self.projectsMountWarning = warning;
                write_projects_warning(point, warning);
            }
        }

        for (NSString *point in config.extraMounts) {
            mkdir_p(point.fileSystemRepresentation);
            int mountErr = do_mount(&realfs, config.extraMounts[point].fileSystemRepresentation, point.fileSystemRepresentation, "", 0);
            if (mountErr < 0)
                NSLog(@"Pocketbox: mount of %@ failed (%d)", point, mountErr);
        }

        [self writeResolvConf];

        exit_hook = pb_exit_hook;
        die_handler = pb_die_handler;
#if !TARGET_OS_SIMULATOR
        NSString *sockTmp = [NSTemporaryDirectory() stringByAppendingString:@"pbsock"];
        sock_tmp_prefix = strdup(sockTmp.UTF8String);
#endif

        stage = @"starting the console";
        tty_drivers[TTY_CONSOLE_MAJOR] = &pb_console_driver;
        set_console_device(TTY_CONSOLE_MAJOR, 1);
        err = create_stdio("/dev/console", TTY_CONSOLE_MAJOR, 1);
        if (err >= 0) {
            stage = @"starting init";
            const char *envp = "TERM=xterm-256color\0"
                               "HOME=/root\0"
                               "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin\0"
                               "PYTHONMALLOC=malloc\0";
            err = do_execve(argv, config.firstProcessCommand.count, argv, envp);
            if (err >= 0)
                err = task_start(current);
        }
        if (err < 0) {
            task_discard_unstarted(current);
        }
        current = NULL;
        if (err >= 0) {
            NSURL *cleanup = nil;
            self.rootSwapCommitted = PBCommitRootSwap(config.rootDirectory, &cleanup);
            obsoleteRoot = cleanup;
            self.bootDate = [NSDate date];
            self.booted = YES;
        }
    });
    if (requiresRelaunch) {
        if (error)
            *error = PBError(PBRuntimeErrorBootFailed, @"Close and reopen Pocketbox to restart Linux.");
        return NO;
    }
    if (err < 0) {
        NSString *nextStep = self.mountedRootPath ? @" Close and reopen Pocketbox to try again." : @"";
        if (error)
            *error = PBError(PBRuntimeErrorBootFailed,
                             [NSString stringWithFormat:@"Linux failed while %@ (error %d).%@", stage, err, nextStep]);
        return NO;
    }
    if (obsoleteRoot) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            PBRemoveRootArtifact(obsoleteRoot);
        });
    }
    return YES;
}

- (void)writeResolvConf {
    struct __res_state res;
    BOOL ok = res_ninit(&res) == 0;
    NSMutableString *conf = [NSMutableString new];
    int written = 0;
    if (ok && res.nscount > 0) {
        union res_sockaddr_union servers[NI_MAXSERV];
        int found = res_getservers(&res, servers, NI_MAXSERV);
        char address[NI_MAXHOST];
        for (int i = 0; i < found; i++) {
            if (servers[i].sin.sin_len == 0)
                continue;
            if (getnameinfo((struct sockaddr *) &servers[i].sin, servers[i].sin.sin_len, address, sizeof(address), NULL, 0, NI_NUMERICHOST) != 0)
                continue;
            [conf appendFormat:@"nameserver %s\n", address];
            written++;
        }
    }
    if (ok)
        res_nclose(&res);
    if (written == 0)
        [conf appendString:@"nameserver 1.1.1.1\nnameserver 8.8.8.8\n"];
    write_guest_file("/etc/resolv.conf", [conf dataUsingEncoding:NSUTF8StringEncoding], 0644, O_TRUNC_);
}

- (void)refreshDNS {
    if (!self.booted)
        return;
    dispatch_async(self.kernelQueue, ^{
        current = pid_get_task(1);
        if (current)
            [self writeResolvConf];
        current = NULL;
    });
}

#pragma mark Processes

- (PBTerminalChannel *)spawn:(NSArray<NSString *> *)argv environment:(NSArray<NSString *> *)environment
                     columns:(int)columns rows:(int)rows error:(NSError **)error {
    if (argv.firstObject.length == 0) {
        if (error) *error = PBError(PBRuntimeErrorSpawnFailed, @"Empty command.");
        return nil;
    }
    char packedArguments[8192], packedEnvironment[16384];
    NSString *argumentError = pack_args(argv, packedArguments, sizeof(packedArguments), @"Command arguments")
        ?: pack_args(environment, packedEnvironment, sizeof(packedEnvironment), @"Environment variables");
    if (!argumentError && [environment containsObject:@""])
        argumentError = @"Environment variables contain an empty entry.";
    if (argumentError) {
        if (error) *error = PBError(PBRuntimeErrorSpawnFailed, argumentError);
        return nil;
    }
    if (!self.booted) {
        if (error) *error = PBError(PBRuntimeErrorNotBooted, @"Linux is not running yet.");
        return nil;
    }
    const char *args = packedArguments;
    const char *env = packedEnvironment;
    PBTerminalChannel *channel = [PBTerminalChannel new];
    __block int err = 0;
    dispatch_sync(self.kernelQueue, ^{
        err = become_new_init_child();
        if (err < 0) {
            current = NULL;
            return;
        }
        pendingChannel = channel;
        struct tty *tty = pty_open_fake(&pb_pty_driver);
        pendingChannel = nil;
        if (IS_ERR(tty)) {
            err = (int) PTR_ERR(tty);
            task_discard_unstarted(current);
            current = NULL;
            return;
        }
        lock(&tty->lock);
        tty_set_winsize(tty, (struct winsize_) {.col = (word_t) MAX(columns, 20), .row = (word_t) MAX(rows, 5)});
        unlock(&tty->lock);
        char path[64];
        snprintf(path, sizeof(path), "/dev/pts/%d", tty->num);
        err = create_stdio(path, TTY_PSEUDO_SLAVE_MAJOR, tty->num);
        if (err < 0) {
            task_discard_unstarted(current);
            current = NULL;
            tty_release(tty);
            return;
        }
        err = do_execve(args, argv.count, args, env);
        if (err < 0) {
            task_discard_unstarted(current);
            current = NULL;
            tty_release(tty);
            return;
        }
        channel.pid = current->pid;
        if (self.projectsMountWarning) {
            NSString *notice = [NSString stringWithFormat:@"\r\nPocketbox: %@\r\n\r\n", self.projectsMountWarning];
            NSData *data = [notice dataUsingEncoding:NSUTF8StringEncoding];
            [channel writeOutput:data.bytes length:data.length];
        }
        err = task_start(current);
        if (err < 0) {
            task_discard_unstarted(current);
            tty_release(tty);
        }
        current = NULL;
    });
    if (err < 0) {
        if (error)
            *error = PBError(PBRuntimeErrorSpawnFailed,
                             [NSString stringWithFormat:@"Could not start %@ (error %d).", argv.firstObject, err]);
        return nil;
    }
    dispatch_block_t record = ^{ [self.channelsByPid setObject:channel forKey:@(channel.pid)]; };
    if (NSThread.isMainThread) record(); else dispatch_sync(dispatch_get_main_queue(), record);
    return channel;
}

static int write_guest_file_as_init(NSString *path, NSData *contents, int mode) {
    current = pid_get_task(1);
    if (current == NULL)
        return _ESRCH;
    int err = write_guest_file(path.fileSystemRepresentation, contents, mode, O_TRUNC_);
    current = NULL;
    return err;
}

- (BOOL)writeGuestFile:(NSString *)path contents:(NSData *)contents mode:(int)mode error:(NSError **)error {
    if (!self.booted) {
        if (error) *error = PBError(PBRuntimeErrorNotBooted, @"Linux is not running yet.");
        return NO;
    }
    __block int err = 0;
    dispatch_sync(self.kernelQueue, ^{
        err = write_guest_file_as_init(path, contents, mode);
    });
    if (err < 0) {
        if (error)
            *error = PBError(PBRuntimeErrorGuestIO, [NSString stringWithFormat:@"Could not write %@ (error %d).", path, err]);
        return NO;
    }
    return YES;
}

- (BOOL)applyHostname:(NSString *)hostname error:(NSError **)error {
    NSData *bytes = PBHostnameBytes(hostname);
    if (!bytes) {
        if (error) *error = PBError(PBRuntimeErrorGuestIO, @"The Linux machine name is invalid.");
        return NO;
    }
    if (!self.booted) {
        if (error) *error = PBError(PBRuntimeErrorNotBooted, @"Linux is not running yet.");
        return NO;
    }
    NSData *contents = [[hostname stringByAppendingString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    __block int err = 0;
    dispatch_sync(self.kernelQueue, ^{
        err = write_guest_file_as_init(@"/etc/hostname", contents, 0644);
        if (err >= 0)
            PBPublishHostname(bytes);
    });
    if (err < 0) {
        if (error)
            *error = PBError(PBRuntimeErrorGuestIO, [NSString stringWithFormat:@"Could not write /etc/hostname (error %d).", err]);
        return NO;
    }
    return YES;
}

- (NSArray<PBGuestProcess *> *)processes {
    if (!self.booted)
        return @[];
    struct ProcessRecord {
        int pid;
        int parentPid;
        BOOL zombie;
        char name[sizeof(((struct task *) 0)->comm) + 1];
    };
    struct ProcessRecord *records = malloc(MAX_PID * sizeof(*records));
    if (!records)
        return @[];
    size_t count = 0;
    lock(&pids_lock);
    for (int i = 1; i <= MAX_PID; i++) {
        struct task *task = pid_get_task_zombie(i);
        if (task == NULL || task->pid != task->tgid)
            continue;
        struct ProcessRecord *record = &records[count++];
        record->pid = task->pid;
        record->parentPid = task->parent ? task->parent->pid : 0;
        record->zombie = task->zombie;
        memcpy(record->name, task->comm, sizeof(task->comm));
        record->name[sizeof(task->comm)] = '\0';
    }
    unlock(&pids_lock);

    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (size_t i = 0; i < count; i++) {
        const struct ProcessRecord *record = &records[i];
        PBGuestProcess *process = [PBGuestProcess new];
        process.pid = record->pid;
        process.parentPid = record->parentPid;
        process.name = [NSString stringWithUTF8String:record->name] ?: @"?";
        process.zombie = record->zombie;
        [result addObject:process];
    }
    free(records);
    return result;
}

- (BOOL)sendSignal:(int)signal toPid:(int)pid {
    if (!self.booted || pid <= 1 || pid > MAX_PID)
        return NO;
    BOOL sent = NO;
    lock(&pids_lock);
    struct task *task = pid_get_task(pid);
    if (task != NULL && !task->zombie) {
        send_signal(task, signal, SIGINFO_NIL);
        sent = YES;
    }
    unlock(&pids_lock);
    return sent;
}

#pragma mark Host information

+ (NSArray<PBListeningSocket *> *)listeningSockets {
    NSMutableArray *result = [NSMutableArray new];
    NSMutableSet *seen = [NSMutableSet new];
    struct rlimit limit;
    int maxFd = getrlimit(RLIMIT_NOFILE, &limit) == 0 ? (int) MIN(limit.rlim_cur, 65536) : 4096;
    for (int fd = 0; fd < maxFd; fd++) {
        struct stat st;
        if (fstat(fd, &st) != 0 || !S_ISSOCK(st.st_mode))
            continue;
        // Darwin does not support SO_ACCEPTCONN. A TCP socket with a local
        // port but no peer (ENOTCONN) is listening, or briefly, a connect in
        // progress; PortMonitor filters the latter by requiring two scans.
        int type = 0;
        socklen_t len = sizeof(type);
        if (getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &len) != 0 || type != SOCK_STREAM)
            continue;
        struct sockaddr_storage peer;
        socklen_t peerLen = sizeof(peer);
        if (getpeername(fd, (struct sockaddr *) &peer, &peerLen) == 0 || errno != ENOTCONN)
            continue;
        struct sockaddr_storage addr;
        socklen_t addrLen = sizeof(addr);
        if (getsockname(fd, (struct sockaddr *) &addr, &addrLen) != 0)
            continue;
        PBListeningSocket *socket = [PBListeningSocket new];
        char host[INET6_ADDRSTRLEN] = {0};
        if (addr.ss_family == AF_INET) {
            struct sockaddr_in *in = (struct sockaddr_in *) &addr;
            socket.port = ntohs(in->sin_port);
            inet_ntop(AF_INET, &in->sin_addr, host, sizeof(host));
            socket.allInterfaces = in->sin_addr.s_addr == htonl(INADDR_ANY);
        } else if (addr.ss_family == AF_INET6) {
            struct sockaddr_in6 *in6 = (struct sockaddr_in6 *) &addr;
            socket.port = ntohs(in6->sin6_port);
            inet_ntop(AF_INET6, &in6->sin6_addr, host, sizeof(host));
            socket.ipv6 = YES;
            socket.allInterfaces = IN6_IS_ADDR_UNSPECIFIED(&in6->sin6_addr);
        } else {
            continue;
        }
        socket.address = [NSString stringWithUTF8String:host] ?: @"";
        NSString *key = [NSString stringWithFormat:@"%d/%@", socket.port, socket.address];
        if (socket.port == 0 || [seen containsObject:key])
            continue;
        [seen addObject:key];
        [result addObject:socket];
    }
    return result;
}

// The iOS SDK does not ship <net/route.h>; these mirror the stable Darwin ABI.
struct pb_rt_metrics {
    uint32_t rmx_locks, rmx_mtu, rmx_hopcount;
    int32_t rmx_expire;
    uint32_t rmx_recvpipe, rmx_sendpipe, rmx_ssthresh, rmx_rtt, rmx_rttvar, rmx_pksent, rmx_state;
    uint32_t rmx_filler[3];
};
struct pb_rt_msghdr {
    unsigned short rtm_msglen;
    unsigned char rtm_version, rtm_type;
    unsigned short rtm_index;
    int rtm_flags, rtm_addrs;
    pid_t rtm_pid;
    int rtm_seq, rtm_errno, rtm_use;
    uint32_t rtm_inits;
    struct pb_rt_metrics rtm_rmx;
};
#define PB_NET_RT_FLAGS 2
#define PB_RTF_GATEWAY 0x2
#define PB_RTA_DST 0x1
#define PB_RTA_GATEWAY 0x2
#define PB_RTAX_MAX 8
#define PB_SA_ROUNDUP(a) ((a) > 0 ? (1 + (((a) - 1) | (sizeof(uint32_t) - 1))) : sizeof(uint32_t))

+ (NSString *)defaultGatewayIPv4 {
    int mib[6] = {CTL_NET, PF_ROUTE, 0, AF_INET, PB_NET_RT_FLAGS, PB_RTF_GATEWAY};
    size_t needed = 0;
    if (sysctl(mib, 6, NULL, &needed, NULL, 0) != 0 || needed == 0)
        return nil;
    char *buffer = malloc(needed);
    if (buffer == NULL)
        return nil;
    NSString *result = nil;
    if (sysctl(mib, 6, buffer, &needed, NULL, 0) == 0) {
        for (char *next = buffer; next < buffer + needed && result == nil; ) {
            struct pb_rt_msghdr *rtm = (struct pb_rt_msghdr *) next;
            if (rtm->rtm_msglen == 0)
                break;
            struct sockaddr *sa = (struct sockaddr *) (rtm + 1);
            struct sockaddr *addrs[PB_RTAX_MAX] = {0};
            for (int i = 0; i < PB_RTAX_MAX; i++) {
                if (rtm->rtm_addrs & (1 << i)) {
                    addrs[i] = sa;
                    sa = (struct sockaddr *) ((char *) sa + PB_SA_ROUNDUP(sa->sa_len));
                }
            }
            struct sockaddr *dst = addrs[0], *gw = addrs[1];
            if ((rtm->rtm_addrs & (PB_RTA_DST | PB_RTA_GATEWAY)) == (PB_RTA_DST | PB_RTA_GATEWAY) &&
                    dst && gw && dst->sa_family == AF_INET && gw->sa_family == AF_INET &&
                    ((struct sockaddr_in *) dst)->sin_addr.s_addr == INADDR_ANY) {
                char host[INET_ADDRSTRLEN];
                if (inet_ntop(AF_INET, &((struct sockaddr_in *) gw)->sin_addr, host, sizeof(host)))
                    result = [NSString stringWithUTF8String:host];
            }
            next += rtm->rtm_msglen;
        }
    }
    free(buffer);
    return result;
}

+ (uint64_t)hostMemoryFootprint {
    task_vm_info_data_t info = {0};
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t) &info, &count) != KERN_SUCCESS)
        return 0;
    return info.phys_footprint;
}

+ (uint64_t)hostMemoryAvailable {
    return os_proc_available_memory();
}

+ (NSString *)lastFatalMessage {
    return [NSString stringWithContentsOfURL:FatalMessageURL() encoding:NSUTF8StringEncoding error:nil];
}

+ (void)clearLastFatalMessage {
    PBRemoveRootArtifact(FatalMessageURL());
}

@end
