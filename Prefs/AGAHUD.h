#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <pthread.h>
#import <dlfcn.h>
#import <ptrauth.h>
#import "AGALog.h"

#define AGA_HUD_TAG 0xa6a
#define AGA_HUD_WIDE 236

// the library an address is in
static inline NSString *AGAImageAt(uintptr_t address) {
	Dl_info info;
	if (!address || !dladdr((void *)address, &info) || !info.dli_fname) return @"?";
	return @(info.dli_fname).lastPathComponent;
}

// which library a thread is running right now, or who called into the system one
static inline NSString *AGAThreadWhere(thread_t thread) {
#if defined(__arm64__)
	arm_thread_state64_t state;
	mach_msg_type_number_t count = ARM_THREAD_STATE64_COUNT;
	if (thread_get_state(thread, ARM_THREAD_STATE64, (thread_state_t)&state, &count) != KERN_SUCCESS) return @"?";
#if __has_feature(ptrauth_calls)
	uintptr_t pc = (uintptr_t)ptrauth_strip(state.__opaque_pc, ptrauth_key_asia);
	uintptr_t lr = (uintptr_t)ptrauth_strip(state.__opaque_lr, ptrauth_key_asia);
#else
	uintptr_t pc = (uintptr_t)state.__pc, lr = (uintptr_t)state.__lr;
#endif
	NSString *image = AGAImageAt(pc);
	if ([image hasPrefix:@"libsystem"] || [image hasPrefix:@"libobjc"]) image = AGAImageAt(lr);
	return image;
#else
	return @"?";
#endif
}

// a small overlay like Apple's Metal HUD, once a second: CPU and memory of the process it is
// in, how much the tweak's own code takes, and the busiest threads
@interface AGAHUD : UIView
@end
@implementation AGAHUD {
	NSTimer *_timer;
	double _total, _main, _memory;
	double _history[40];
	uint64_t _sampled;
	NSString *_details;
}

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, AGA_HUD_WIDE, 74)])) {
		self.tag = AGA_HUD_TAG;
		self.userInteractionEnabled = NO;
		self.opaque = NO;
		self.layer.zPosition = 1000;
	}
	return self;
}

// the timer only runs while the overlay is on screen
- (void)didMoveToWindow {
	[super didMoveToWindow];
	[_timer invalidate];
	_timer = nil;
	if (!self.window) return;
	__weak AGAHUD *weakSelf = self;
	_timer = [NSTimer timerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { [weakSelf sample]; }];
	[NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];
	[self sample];
}

// percent of one core, so several busy threads can add up to more than 100
- (void)sample {
	thread_act_array_t threads;
	mach_msg_type_number_t count = 0;
	if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS) return;
	thread_t main = pthread_mach_thread_np(pthread_self());
	_total = _main = 0;
	NSMutableDictionary<NSString *, NSNumber *> *busy = [NSMutableDictionary dictionary];
	for (mach_msg_type_number_t i = 0; i < count; i++) {
		thread_basic_info_data_t info;
		mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
		if (thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &size) == KERN_SUCCESS && !(info.flags & TH_FLAGS_IDLE)) {
			double usage = info.cpu_usage * 100.0 / TH_USAGE_SCALE;
			_total += usage;
			if (threads[i] == main) _main = usage;
			if (usage >= 0.1) {
				thread_extended_info_data_t extended;
				mach_msg_type_number_t length = THREAD_EXTENDED_INFO_COUNT;
				NSString *name = @"";
				if (thread_info(threads[i], THREAD_EXTENDED_INFO, (thread_info_t)&extended, &length) == KERN_SUCCESS) name = @(extended.pth_name) ?: @"";
				if (threads[i] == main) name = @"main";
				else if (!name.length) name = @"worker";
				NSString *label = [NSString stringWithFormat:@"%@ · %@", name.length > 14 ? [name substringToIndex:14] : name, AGAThreadWhere(threads[i])];
				busy[label] = @(busy[label].doubleValue + usage);
			}
		}
		mach_port_deallocate(mach_task_self(), threads[i]);
	}
	vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
	task_vm_info_data_t vm;
	mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
	if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &size) == KERN_SUCCESS) _memory = vm.phys_footprint / 1048576.0;
	memmove(_history, _history + 1, sizeof(_history) - sizeof(double));
	_history[39] = _total;
	uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	double elapsed = _sampled ? now - _sampled : 0;
	_sampled = now;
	NSMutableString *details = [NSMutableString stringWithString:@"\nTweak code"];
	NSArray *names = @[@"layout", @"drawing", @"effects", @"video/GIF fx", @"Lua", @"wallpaper"];
	for (int i = 0; i < AGAProfCount; i++) {
		uint64_t spent = AGAProfTake((AGAProfSection)i);
		if (elapsed > 0 && spent) [details appendFormat:@"\n %5.1f%% %@", spent * 100.0 / elapsed, names[i]];
	}
	[details appendString:@"\nBusiest threads"];
	NSArray *order = [busy keysSortedByValueUsingComparator:^(NSNumber *a, NSNumber *b) { return [b compare:a]; }];
	for (NSString *label in [order subarrayWithRange:NSMakeRange(0, MIN(5, order.count))]) [details appendFormat:@"\n %5.1f%% %@", busy[label].doubleValue, label];
	_details = details;
	// grows downwards, the top stays where it is
	CGFloat high = 74 + [details componentsSeparatedByString:@"\n"].count * 12;
	self.center = CGPointMake(self.center.x, self.center.y + (high - self.bounds.size.height) / 2);
	self.bounds = CGRectMake(0, 0, AGA_HUD_WIDE, high);
	[self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
	[[UIColor colorWithWhite:0 alpha:0.65] setFill];
	[[UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:8] fill];
	NSString *text = [NSString stringWithFormat:@"CPU  %5.1f%%\nMain %5.1f%%\nMem  %5.0f MB", _total, _main, _memory];
	text = [text stringByAppendingString:_details ?: @""];
	[text drawAtPoint:CGPointMake(8, 5) withAttributes:@{NSFontAttributeName: [UIFont monospacedSystemFontOfSize:10 weight:UIFontWeightMedium], NSForegroundColorAttributeName: UIColor.whiteColor}];
	// the last 40 seconds, full height is one core
	[[UIColor colorWithRed:0.3 green:0.9 blue:0.4 alpha:1] setFill];
	for (int i = 0; i < 40; i++) {
		CGFloat height = MIN(1, _history[i] / 100) * 22;
		UIRectFill(CGRectMake(8 + i * 4, self.bounds.size.height - 4 - height, 3, height));
	}
}
@end
