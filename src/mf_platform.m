#import <Cocoa/Cocoa.h>
#import "mf_a11y.h"
#import "mf_platform.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

/* =========================================================================
 * 1. Native macOS System Accessibility Preferences & VoiceOver Announcements
 * ========================================================================= */
MfA11yPrefs mf_a11y_query_os_prefs(void) {
    MfA11yPrefs p = { false, false, false, 1.0f };
    NSWorkspace *ws = [NSWorkspace sharedWorkspace];
    if (ws) {
        p.reduced_motion = ws.accessibilityDisplayShouldReduceMotion ? true : false;
        p.high_contrast  = ws.accessibilityDisplayShouldIncreaseContrast ? true : false;
        p.voiceover_enabled = ws.isVoiceOverEnabled ? true : false;
    }
    return p;
}

void mf_a11y_announce(const char *utf8_message) {
    if (!utf8_message || !*utf8_message) return;
    NSString *msg = [NSString stringWithUTF8String:utf8_message];
    if (!msg) return;
    id target = [NSApp mainWindow] ?: (id)NSApp;
    if (!target) return;
    NSDictionary *info = @{
        NSAccessibilityAnnouncementKey: msg,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityMedium)
    };
    NSAccessibilityPostNotificationWithUserInfo(target, NSAccessibilityAnnouncementRequestedNotification, info);
}

/* =========================================================================
 * 2. Native macOS VoiceOver NSAccessibilityElement Wrapper for Metal Widgets
 * ========================================================================= */
@interface MFA11yElement : NSAccessibilityElement
@property (nonatomic, weak) NSView *hostView;
@property (nonatomic, assign) MfA11yTree *tree;
@property (nonatomic, assign) uint64_t nodeId;
@property (nonatomic, assign) MfA11yNode snapshot;
@end

static NSAccessibilityRole mf_ns_role(MfA11yRole r) {
    switch (r) {
        case MF_A11Y_BUTTON:       return NSAccessibilityButtonRole;
        case MF_A11Y_TOGGLE:       return NSAccessibilityCheckBoxRole;
        case MF_A11Y_SLIDER:       return NSAccessibilitySliderRole;
        case MF_A11Y_TAB:          return NSAccessibilityRadioButtonRole;
        case MF_A11Y_TEXT_FIELD:   return NSAccessibilityTextFieldRole;
        case MF_A11Y_POPUP_BUTTON: return NSAccessibilityPopUpButtonRole;
        case MF_A11Y_PROGRESS:     return NSAccessibilityProgressIndicatorRole;
        case MF_A11Y_STATIC_TEXT:  return NSAccessibilityStaticTextRole;
        case MF_A11Y_DIALOG:       return NSAccessibilitySheetRole;
        default:                   return NSAccessibilityGroupRole;
    }
}

@protocol MFMetalWakeTarget <NSObject>
- (void)wake;
@end

@protocol MFMetalViewHost <NSObject>
- (id<MFMetalWakeTarget>)metalContext;
@optional
- (MfA11yTree *)a11yTree;
@end

@implementation MFA11yElement

- (const MfA11yNode *)liveNode {
    NSView *v = _hostView;
    if (_tree && v) {
        if ([v respondsToSelector:@selector(a11yTree)] &&
            [(id<MFMetalViewHost>)v a11yTree] != _tree) {
            return &_snapshot;
        }
        int idx = mf_a11y_find_by_id(_tree, _nodeId);
        if (idx >= 0 && (uint32_t)idx < _tree->count) {
            return &_tree->nodes[idx];
        }
    }
    return &_snapshot;
}

- (void)wakeHostView {
    NSView *v = _hostView;
    if (!v) return;
    if ([v respondsToSelector:@selector(metalContext)]) {
        id<MFMetalWakeTarget> ctx = [(id<MFMetalViewHost>)v metalContext];
        if ([ctx respondsToSelector:@selector(wake)]) [ctx wake];
    }
    [v setNeedsDisplay:YES];
}

- (BOOL)isEqual:(id)object {
    if (object == self) return YES;
    if (![object isKindOfClass:[MFA11yElement class]]) return NO;
    MFA11yElement *other = (MFA11yElement *)object;
    return other.hostView == _hostView && other.nodeId == _nodeId;
}

- (NSUInteger)hash {
    return (NSUInteger)_nodeId;
}

- (NSAccessibilityRole)accessibilityRole {
    return mf_ns_role([self liveNode]->role);
}

- (NSString *)accessibilityLabel {
    NSString *s = [NSString stringWithUTF8String:[self liveNode]->label];
    return s ?: @"";
}

- (NSString *)accessibilityHelp {
    const MfA11yNode *n = [self liveNode];
    if (!n->help_text[0]) return nil;
    return [NSString stringWithUTF8String:n->help_text];
}

- (id)accessibilityValue {
    const MfA11yNode *n = [self liveNode];
    if (n->role == MF_A11Y_TOGGLE || n->role == MF_A11Y_TAB) {
        return @(n->checked || n->selected ? 1 : 0);
    }
    if (n->role == MF_A11Y_SLIDER || n->role == MF_A11Y_PROGRESS) {
        return @(n->numeric_value);
    }
    if (n->value_text[0]) {
        return [NSString stringWithUTF8String:n->value_text];
    }
    return nil;
}

- (id)accessibilityMinValue { return @([self liveNode]->min_value); }
- (id)accessibilityMaxValue { return @([self liveNode]->max_value); }
- (BOOL)isAccessibilityEnabled { return ![self liveNode]->disabled; }
- (BOOL)isAccessibilityFocused { return _tree && _tree->focused_id == _nodeId; }

- (void)setAccessibilityFocused:(BOOL)focused {
    if (!_tree) return;
    if (focused) mf_a11y_set_focus(_tree, _nodeId, true);
    else if (_tree->focused_id == _nodeId) mf_a11y_clear_focus(_tree);
    [self wakeHostView];
}

- (NSRect)accessibilityFrame {
    NSView *v = _hostView;
    if (!v || !v.window) return NSZeroRect;
    const MfA11yNode *n = [self liveNode];
    CGFloat vh = v.bounds.size.height;
    /* Convert top-left logical points -> Cocoa view coords -> screen coords */
    CGFloat vy = v.isFlipped ? n->y : (vh - (n->y + n->h));
    NSRect vr = NSMakeRect(n->x, vy, n->w, n->h);
    NSRect wr = [v convertRect:vr toView:nil];
    return [v.window convertRectToScreen:wr];
}

- (BOOL)accessibilityPerformPress {
    const MfA11yNode *n = [self liveNode];
    if (!_tree || n->disabled) return NO;
    mf_a11y_set_focus(_tree, _nodeId, true);
    mf_a11y_trigger_focused(_tree);
    [self wakeHostView];
    return YES;
}

@end

NSArray<NSAccessibilityElement *> *mf_a11y_build_elements(NSView *hostView, MfA11yTree *tree) {
    if (!hostView || !tree || tree->count == 0) return @[];
    NSMutableArray<NSAccessibilityElement *> *arr = [NSMutableArray arrayWithCapacity:tree->count];
    for (uint32_t i = 0; i < tree->count; i++) {
        MFA11yElement *el = [[MFA11yElement alloc] init];
        el.accessibilityParent = hostView;
        el.hostView = hostView;
        el.tree = tree;
        el.nodeId = tree->nodes[i].id;
        el.snapshot = tree->nodes[i];
        [arr addObject:el];
    }
    return arr;
}

/* =========================================================================
 * 3. Full UTF-8 Clipboard, Force Touch Haptics, System Appearance & Dialogs
 * ========================================================================= */
bool mf_clipboard_set(const char *utf8) {
    if (!utf8) return false;
    NSString *str = [NSString stringWithUTF8String:utf8];
    if (!str) return false;
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    return [pb setString:str forType:NSPasteboardTypeString] ? true : false;
}

size_t mf_clipboard_get(char *out_buf, size_t cap) {
    if (!out_buf || cap == 0) return 0;
    out_buf[0] = '\0';
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    NSString *str = [pb stringForType:NSPasteboardTypeString];
    if (!str) return 0;
    const char *u8 = [str UTF8String];
    if (!u8) return 0;
    size_t len = strlen(u8);
    if (len >= cap) {
        len = cap - 1;
        /* Avoid splitting a multi-byte UTF-8 sequence */
        while (len > 0 && ((unsigned char)u8[len] & 0xC0) == 0x80) {
            len--;
        }
    }
    memcpy(out_buf, u8, len);
    out_buf[len] = '\0';
    return len;
}

void mf_haptic_perform(MfHapticKind kind) {
    NSHapticFeedbackPattern pat = NSHapticFeedbackPatternGeneric;
    if (kind == MF_HAPTIC_ALIGNMENT) pat = NSHapticFeedbackPatternAlignment;
    else if (kind == MF_HAPTIC_LEVEL_CHANGE) pat = NSHapticFeedbackPatternLevelChange;
    [[NSHapticFeedbackManager defaultPerformer] performFeedbackPattern:pat
                                                       performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

void mf_cursor_set(MfCursorKind kind) {
    NSCursor *cursor = nil;
    switch (kind) {
        case MF_CURSOR_POINTING_HAND: cursor = [NSCursor pointingHandCursor]; break;
        case MF_CURSOR_IBEAM:         cursor = [NSCursor IBeamCursor]; break;
        case MF_CURSOR_RESIZE_LR:     cursor = [NSCursor resizeLeftRightCursor]; break;
        case MF_CURSOR_RESIZE_UD:     cursor = [NSCursor resizeUpDownCursor]; break;
        case MF_CURSOR_ARROW:
        default:                      cursor = [NSCursor arrowCursor]; break;
    }
    if (cursor) [cursor set];
}

bool mf_os_is_dark_mode(void) {
    NSAppearance *app = [NSApp effectiveAppearance];
    if (!app) return false;
    NSAppearanceName best = [app bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    return [best isEqualToString:NSAppearanceNameDarkAqua] ? true : false;
}

bool mf_file_write_atomic(const char *path, const void *data, size_t len) {
    if (!path || !*path || (!data && len > 0)) return false;
    char tmp[1024];
    int n = snprintf(tmp, sizeof(tmp), "%s.tmp.XXXXXX", path);
    if (n <= 0 || (size_t)n >= sizeof(tmp)) return false;
    int fd = mkstemp(tmp);
    if (fd < 0) return false;
    FILE *f = fdopen(fd, "wb");
    if (!f) { close(fd); unlink(tmp); return false; }
    bool ok = (len == 0) || (fwrite(data, 1, len, f) == len);
    if (ok) ok = (fflush(f) == 0);
    if (ok && fsync(fileno(f)) != 0 && errno != EINVAL && errno != ENOTSUP) ok = false;
    if (fclose(f) != 0) ok = false;
    if (!ok) { unlink(tmp); return false; }
    if (rename(tmp, path) != 0) { unlink(tmp); return false; }
    return true;
}

bool mf_dialog_open_file(const char *title, const char *allowed_ext, char *out_path, size_t cap) {
    (void)allowed_ext;
    if (!out_path || cap == 0) return false;
    out_path[0] = '\0';
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    if (title) {
        NSString *t = [NSString stringWithUTF8String:title];
        if (t) panel.title = t;
    }
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    if ([panel runModal] == NSModalResponseOK && panel.URL.path) {
        const char *u8 = [panel.URL.path UTF8String];
        if (!u8) return false;
        size_t len = strlen(u8);
        if (len >= cap) return false;
        memcpy(out_path, u8, len + 1);
        return true;
    }
    return false;
}

bool mf_dialog_save_file(const char *title, const char *default_name, char *out_path, size_t cap) {
    if (!out_path || cap == 0) return false;
    out_path[0] = '\0';
    NSSavePanel *panel = [NSSavePanel savePanel];
    if (title) {
        NSString *t = [NSString stringWithUTF8String:title];
        if (t) panel.title = t;
    }
    if (default_name) {
        NSString *dn = [NSString stringWithUTF8String:default_name];
        if (dn) panel.nameFieldStringValue = dn;
    }
    if ([panel runModal] == NSModalResponseOK && panel.URL.path) {
        const char *u8 = [panel.URL.path UTF8String];
        if (!u8) return false;
        size_t len = strlen(u8);
        if (len >= cap) return false;
        memcpy(out_path, u8, len + 1);
        return true;
    }
    return false;
}
