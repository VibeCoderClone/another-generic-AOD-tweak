#import <UIKit/UIKit.h>
#import <mach/mach.h>
#import <pthread.h>

#define AGA_HUD_TAG 0xa6a

// a small overlay like Apple's Metal HUD: CPU and memory of the process it is in, once a second
@interface AGAHUD : UIView
@end
@implementation AGAHUD {
	NSTimer *_timer;
	double _total, _main, _memory;
	double _history[40];
}

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:CGRectMake(frame.origin.x, frame.origin.y, 176, 74)])) {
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
	for (mach_msg_type_number_t i = 0; i < count; i++) {
		thread_basic_info_data_t info;
		mach_msg_type_number_t size = THREAD_BASIC_INFO_COUNT;
		if (thread_info(threads[i], THREAD_BASIC_INFO, (thread_info_t)&info, &size) == KERN_SUCCESS && !(info.flags & TH_FLAGS_IDLE)) {
			double usage = info.cpu_usage * 100.0 / TH_USAGE_SCALE;
			_total += usage;
			if (threads[i] == main) _main = usage;
		}
		mach_port_deallocate(mach_task_self(), threads[i]);
	}
	vm_deallocate(mach_task_self(), (vm_address_t)threads, count * sizeof(thread_t));
	task_vm_info_data_t vm;
	mach_msg_type_number_t size = TASK_VM_INFO_COUNT;
	if (task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &size) == KERN_SUCCESS) _memory = vm.phys_footprint / 1048576.0;
	memmove(_history, _history + 1, sizeof(_history) - sizeof(double));
	_history[39] = _total;
	[self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
	[[UIColor colorWithWhite:0 alpha:0.65] setFill];
	[[UIBezierPath bezierPathWithRoundedRect:self.bounds cornerRadius:8] fill];
	NSString *text = [NSString stringWithFormat:@"CPU  %5.1f%%\nMain %5.1f%%\nMem  %5.0f MB", _total, _main, _memory];
	[text drawAtPoint:CGPointMake(8, 5) withAttributes:@{NSFontAttributeName: [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium], NSForegroundColorAttributeName: UIColor.whiteColor}];
	// the last 40 seconds, full height is one core
	[[UIColor colorWithRed:0.3 green:0.9 blue:0.4 alpha:1] setFill];
	for (int i = 0; i < 40; i++) {
		CGFloat height = MIN(1, _history[i] / 100) * 22;
		UIRectFill(CGRectMake(8 + i * 4, 70 - height, 3, height));
	}
}
@end
