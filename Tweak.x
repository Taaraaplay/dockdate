#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#pragma clang diagnostic ignored "-Wdeprecated-declarations"

static const CGFloat kMargin = 1;       // lề trái/phải để chữ không tràn
static const CGFloat kShiftDown = 0.05; // đẩy cụm nút phía trên xuống
static const NSInteger kDateTag = 0x44415445; // thẻ của khối trạng thái
static char kOrigKey, kSetKey;

// Tìm các nút và đường kẻ trên dock
static void DDCollect(UIView *view, UIView *dock, NSMutableArray *buttons, NSMutableArray *lines) {
    for (UIView *v in view.subviews) {
        if (v.tag == kDateTag || v.hidden || v.alpha < 0.05) continue;
        CGSize s = v.bounds.size;
        if ([v isKindOfClass:UIControl.class]) {
            if (s.width >= 20 && s.height >= 20 && s.height < dock.bounds.size.height * 0.25)
                [buttons addObject:v];
        } else if (s.height > 0 && s.height <= 3 && s.width > 10) {
            [lines addObject:v];
        } else {
            DDCollect(v, dock, buttons, lines);
        }
    }
}

// Vị trí gốc do CarFlow đặt (nhớ lại để không bị cộng dồn)
static CGPoint DDOrig(UIView *v) {
    NSValue *set = objc_getAssociatedObject(v, &kSetKey);
    NSValue *orig = objc_getAssociatedObject(v, &kOrigKey);
    CGPoint c = v.center;
    if (!set || fabs(set.CGPointValue.x - c.x) > 0.5 || fabs(set.CGPointValue.y - c.y) > 0.5) {
        orig = [NSValue valueWithCGPoint:c];
        objc_setAssociatedObject(v, &kOrigKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return orig.CGPointValue;
}

static void DDMove(UIView *v, CGPoint c) {
    v.center = c;
    objc_setAssociatedObject(v, &kSetKey, [NSValue valueWithCGPoint:v.center], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static CGFloat DDOrigY(UIView *v, UIView *dock) {
    return [dock convertPoint:DDOrig(v) fromView:v.superview].y;
}

static void DDArrange(UIView *dock) {
    CGFloat height = dock.bounds.size.height;
    if (height < dock.bounds.size.width) return; // chỉ áp dụng cho dock dọc

    NSMutableArray *found = [NSMutableArray array], *lines = [NSMutableArray array];
    DDCollect(dock, dock, found, lines);

    NSMutableArray *buttons = [NSMutableArray array];
    for (UIView *v in found) {
        if (DDOrigY(v, dock) > height * 0.15) [buttons addObject:v]; // bỏ qua vùng giờ
    }
    if (buttons.count < 3) return;
    [buttons sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(DDOrigY(a, dock)) compare:@(DDOrigY(b, dock))];
    }];

    UIView *top = buttons.firstObject;    // lưới ứng dụng
    UIView *bottom = buttons.lastObject;  // chia đôi màn hình
    CGFloat shift = height * kShiftDown;
    CGPoint topPoint = [dock convertPoint:DDOrig(top) fromView:top.superview];
    CGPoint bottomPoint = [dock convertPoint:DDOrig(bottom) fromView:bottom.superview];

    for (UIView *v in [buttons arrayByAddingObjectsFromArray:lines]) {
        CGPoint p = [dock convertPoint:DDOrig(v) fromView:v.superview];
        if (v == top) p = bottomPoint;
        else if (v == bottom) p = CGPointMake(topPoint.x, topPoint.y + shift);
        else if (p.y < height * 0.65) p.y += shift; // mic giữ nguyên
        DDMove(v, [v.superview convertPoint:p fromView:dock]);
    }
}

// Phần trăm pin chính xác lấy từ SpringBoard
static NSInteger DDBattery(void) {
    Class cls = objc_getClass("SBUIController");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    SEL capacity = NSSelectorFromString(@"batteryCapacityAsPercentage");
    if ([cls respondsToSelector:shared]) {
        id ui = ((id (*)(id, SEL))[(id)cls methodForSelector:shared])(cls, shared);
        if ([ui respondsToSelector:capacity])
            return ((int (*)(id, SEL))[ui methodForSelector:capacity])(ui, capacity);
    }
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    return lroundf(UIDevice.currentDevice.batteryLevel * 100);
}

static UILabel *DDLabel(UIView *panel, NSInteger tag, CGRect frame, CGFloat size, NSString *text) {
    UILabel *label = (UILabel *)[panel viewWithTag:tag];
    if (!label) {
        label = [UILabel new];
        label.tag = tag;
        label.textAlignment = NSTextAlignmentCenter;
        label.textColor = UIColor.whiteColor;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        [panel addSubview:label];
    }
    label.font = [UIFont monospacedDigitSystemFontOfSize:size weight:UIFontWeightBold];
    label.frame = frame;
    label.text = text;
    return label;
}

// Vị trí mép trên của nút đầu tiên
static CGFloat DDTopButtonY(UIView *dock) {
    NSMutableArray *buttons = [NSMutableArray array], *lines = [NSMutableArray array];
    DDCollect(dock, dock, buttons, lines);
    CGFloat y = dock.bounds.size.height * 0.25;
    CGFloat best = CGFLOAT_MAX;
    for (UIView *v in buttons) {
        CGRect r = [dock convertRect:v.frame fromView:v.superview];
        if (CGRectGetMidY(r) > dock.bounds.size.height * 0.15) best = MIN(best, CGRectGetMinY(r));
    }
    return best == CGFLOAT_MAX ? y : best;
}

// Ẩn giờ, wifi, pin gốc (dùng mask nên CarFlow không bật lại được)
static void DDHide(UIView *view, UIView *dock, CGFloat limit) {
    for (UIView *v in view.subviews) {
        if (v.tag == kDateTag || [v isKindOfClass:UIControl.class]) continue;
        CGRect r = [dock convertRect:v.bounds fromView:v];
        BOOL inside = r.size.height > 0 && CGRectGetMinY(r) >= 0 && CGRectGetMaxY(r) <= limit
            && CGRectGetMinX(r) >= -2 && CGRectGetMaxX(r) <= dock.bounds.size.width + 2;
        if (inside) {
            if (!v.layer.mask) v.layer.mask = [CALayer layer];
        } else {
            DDHide(v, dock, limit);
        }
    }
}

static void DDStatus(UIView *dock) {
    CGSize size = dock.bounds.size;
    if (size.width <= 0 || size.height < size.width) return; // chỉ dock dọc

    CGFloat limit = DDTopButtonY(dock);
    DDHide(dock.window ?: dock, dock, limit);

    UIView *panel = [dock viewWithTag:kDateTag];
    if (!panel) {
        panel = [UIView new];
        panel.tag = kDateTag;
        panel.userInteractionEnabled = NO;
        [dock addSubview:panel];
    }
    CGFloat w = size.width - kMargin * 2;
    CGFloat h = limit - 6;
    panel.frame = CGRectMake(kMargin, 3, w, h);
    [dock bringSubviewToFront:panel];

    CGFloat row = h / 4.2;
    static NSDateFormatter *time, *day, *date;
    if (!time) {
        NSLocale *vi = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
        time = [NSDateFormatter new]; time.locale = vi; time.dateFormat = @"HH:mm";
        day = [NSDateFormatter new];  day.locale = vi;  day.dateFormat = @"EEE";
        date = [NSDateFormatter new]; date.locale = vi; date.dateFormat = @"dd/MM";
    }
    NSDate *now = [NSDate date];
    DDLabel(panel, 1, CGRectMake(0, 0, w, row * 1.2), MIN(row, 16), [time stringFromDate:now]);
    NSString *weekday = [[day stringFromDate:now] stringByReplacingOccurrencesOfString:@"Th " withString:@"Thứ "];
    DDLabel(panel, 3, CGRectMake(0, row * 2.2, w, row), MIN(row * 0.95, 13), weekday);
    DDLabel(panel, 4, CGRectMake(0, row * 3.2, w, row), MIN(row * 0.95, 13), [date stringFromDate:now]);

    // Icon pin lớn, ghi số phần trăm bên trong
    CGFloat bw = w - 13, bh = MIN(row, 11);
    UIView *body = [panel viewWithTag:5];
    UIView *tip = [panel viewWithTag:6];
    if (!body) {
        body = [UIView new];
        body.tag = 5;
        body.layer.borderWidth = 1;
        body.layer.borderColor = UIColor.whiteColor.CGColor;
        body.layer.cornerRadius = 4;
        body.clipsToBounds = YES;
        UIView *fill = [UIView new];
        fill.tag = 7;
        [body addSubview:fill];
        [panel addSubview:body];
        tip = [UIView new];
        tip.tag = 6;
        tip.backgroundColor = UIColor.whiteColor;
        [panel addSubview:tip];
    }
    body.frame = CGRectMake(5, row * 1.2 + (row - bh) / 2, bw, bh);
    tip.frame = CGRectMake(bw + 6, CGRectGetMidY(body.frame) - bh * 0.2, 2, bh * 0.4);

    NSInteger percent = DDBattery();
    UIDevice.currentDevice.batteryMonitoringEnabled = YES;
    UIDeviceBatteryState state = UIDevice.currentDevice.batteryState;
    BOOL charging = state == UIDeviceBatteryStateCharging || state == UIDeviceBatteryStateFull;
    UIView *fill = [body viewWithTag:7];
    fill.frame = CGRectMake(0, 0, bw * MAX(0, MIN(percent, 100)) / 100.0, bh);
    fill.backgroundColor = charging ? [UIColor colorWithRed:0.1 green:0.55 blue:0.2 alpha:1]
        : percent <= 20 ? [UIColor colorWithRed:0.8 green:0.15 blue:0.1 alpha:1]
        : [UIColor colorWithWhite:0.45 alpha:1];
    UILabel *value = DDLabel(body, 8, body.bounds, bh * 0.8, [NSString stringWithFormat:@"%ld%%", (long)percent]);
    [body bringSubviewToFront:value];
}

// Dock của CarFlow do lớp CPRCarUIController (chạy trong SpringBoard) quản lý
// ===== Nền dock: bỏ bo tròn, lấp đầy mép trái, dịch nội dung sang phải =====
static const CGFloat kShiftRight = 3; // dịch sang phải (point), chỉnh tại đây
static const NSInteger kBackTag = 0x4241434B;

static UIColor *DDBackColor(void) {
    return [UIColor colorWithRed:0.05 green:0.07 blue:0.11 alpha:1];
}

// Xoá nền, viền, góc bo của các lớp lớn làm nền dock (giữ nguyên các nút)
static void DDFlatten(UIView *view, CGFloat minHeight, CGFloat maxWidth) {
    if (view.tag == kBackTag || view.tag == kDateTag || [view isKindOfClass:UIControl.class]) return;
    // chỉ đụng tới lớp cao và hẹp như dock, không đụng phần ứng dụng
    if (view.bounds.size.height >= minHeight && view.bounds.size.width <= maxWidth) {
        if ([NSStringFromClass(view.class) containsString:@"NeonBorder"]) {
            view.hidden = YES;
            return;
        }
        view.backgroundColor = UIColor.clearColor;
        view.layer.borderWidth = 0;
        view.layer.cornerRadius = 0;
        view.layer.shadowOpacity = 0;
        view.layer.mask = nil;
        if ([view isKindOfClass:UIVisualEffectView.class]) ((UIVisualEffectView *)view).effect = nil;
        for (CALayer *layer in view.layer.sublayers) {
            if (layer.delegate || layer.bounds.size.height < minHeight) continue; // lớp của view con
            layer.hidden = YES; // viền phát sáng, nền chuyển màu
        }
    }
    for (UIView *sub in view.subviews) DDFlatten(sub, minHeight, maxWidth);
}

static void DDBackground(UIView *bar) {
    UIView *parent = bar.superview;
    CGSize size = bar.bounds.size;
    if (!parent || !bar.window || size.height < size.width) return; // chỉ dock dọc

    DDFlatten(bar.window, size.height * 0.8, size.width + 16);

    // Khung gốc của dock (chưa tính phần dịch)
    CGRect frame = CGRectMake(bar.center.x - size.width / 2, bar.center.y - size.height / 2,
                              size.width, size.height);
    CGRect inWindow = [parent convertRect:frame toView:bar.window];
    CGRect fill = CGRectMake(0, 0, CGRectGetMaxX(inWindow) + kShiftRight, bar.window.bounds.size.height);

    UIView *back = [parent viewWithTag:kBackTag];
    if (!back) {
        back = [UIView new];
        back.tag = kBackTag;
        back.userInteractionEnabled = NO;
        [parent insertSubview:back belowSubview:bar];
    }
    back.backgroundColor = DDBackColor();
    back.frame = [parent convertRect:fill fromView:bar.window];
    bar.transform = CGAffineTransformMakeTranslation(kShiftRight, 0);
}

static __weak id gController;

static void DDRefresh(void) {
    id controller = gController;
    SEL sel = NSSelectorFromString(@"dockBarView");
    if (![controller respondsToSelector:sel]) return;
    UIView *bar = ((UIView *(*)(id, SEL))[controller methodForSelector:sel])(controller, sel);
    if (bar) {
        DDBackground(bar);
        DDArrange(bar);
        DDStatus(bar);
    }
}

static void DDCapture(id controller) {
    gController = controller;
    dispatch_async(dispatch_get_main_queue(), ^{
        DDRefresh();
        // Cập nhật định kỳ: đổi ngày, dock được dựng lại hoặc đổi kích thước
        static NSTimer *timer;
        if (!timer) {
            timer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
                DDRefresh();
            }];
        }
    });
}

%hook CPRCarUIController

- (void)setDockBarView:(UIView *)view {
    %orig;
    if (view) DDCapture(self);
}

- (void)updateDockStatus {
    %orig;
    DDCapture(self);
}

%end

%ctor {
    if (objc_getClass("CPRCarUIController")) {
        %init;
    } else {
        NSLog(@"[DockDate] Khong tim thay CPRCarUIController");
    }
}
