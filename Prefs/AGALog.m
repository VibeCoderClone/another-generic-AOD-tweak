#import "AGALog.h"
#import <Foundation/NSUserDefaults+Private.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>
#import <time.h>

#define AGA_LOG_FILE "/var/mobile/Documents/agaodt_presist.log"

void AGALogWrite(BOOL error, const char *function, int line, NSString *format, ...) {
	BOOL verbose = [[[NSUserDefaults standardUserDefaults] objectForKey:@"logging" inDomain:@"org.maberu-studio.another-generic-aod-tweak"] boolValue];
	if (!verbose && !error) return;

	va_list arguments;
	va_start(arguments, format);
	NSString *message = [[NSString alloc] initWithFormat:format arguments:arguments];
	va_end(arguments);
	NSString *entry = [NSString stringWithFormat:@"%@ %s:%d %@", error ? @"ERROR" : @"DEBUG", function, line, message];
	NSLog(@"[AGAODT] %@", entry);
	if (!verbose) return;

	// keep one old file, so the log never grows without limit
	struct stat info;
	if (stat(AGA_LOG_FILE, &info) == 0 && info.st_size > 1024 * 1024) rename(AGA_LOG_FILE, AGA_LOG_FILE ".old");

	NSDateFormatter *formatter = [NSDateFormatter new];
	formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
	formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
	NSData *data = [[NSString stringWithFormat:@"%@ %@[%d] %@\n", [formatter stringFromDate:NSDate.date], NSProcessInfo.processInfo.processName, getpid(), entry] dataUsingEncoding:NSUTF8StringEncoding];

	// O_APPEND keeps lines whole when SpringBoard and Settings both write
	int file = open(AGA_LOG_FILE, O_WRONLY | O_APPEND | O_CREAT, 0644);
	if (file < 0) return;
	write(file, data.bytes, data.length);
	close(file);
}

static uint64_t agaProfTotals[AGAProfCount];
static __thread AGAProfScope *agaProfCurrent;

void AGAProfBegin(AGAProfScope *scope) {
	scope->parent = agaProfCurrent;
	agaProfCurrent = scope;
	scope->start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID);
}
void AGAProfEnd(AGAProfScope *scope) {
	uint64_t spent = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - scope->start;
	__atomic_fetch_add(&agaProfTotals[scope->section], spent - MIN(spent, scope->child), __ATOMIC_RELAXED);
	if (scope->parent) scope->parent->child += spent;
	agaProfCurrent = scope->parent;
}
uint64_t AGAProfTake(AGAProfSection section) {
	return __atomic_exchange_n(&agaProfTotals[section], 0, __ATOMIC_RELAXED);
}
