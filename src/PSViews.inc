#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>

static NSColor *hex(unsigned v){
    return [NSColor colorWithSRGBRed:((v>>16)&255)/255. green:((v>>8)&255)/255. blue:(v&255)/255. alpha:1];
}
static NSFont *font(CGFloat size,CGFloat weight){return [NSFont systemFontOfSize:size weight:weight];}
static NSRect r(CGFloat x,CGFloat y,CGFloat w,CGFloat h){return NSMakeRect(round(x),round(y),round(w),round(h));}
static NSTextField *label(NSView *parent,NSString *value,CGFloat size,CGFloat weight,unsigned color){
    NSTextField *l=[NSTextField labelWithString:value];
    l.textColor=hex(color);l.font=font(size,weight);l.lineBreakMode=NSLineBreakByTruncatingTail;
    l.maximumNumberOfLines=1;l.selectable=NO;
    [parent addSubview:l];return l;
}
@interface TopLeftView : NSView @end
@implementation TopLeftView
- (BOOL)isFlipped {return YES;}
@end
// The full-screen counter is outside the sampled video. A double click
// through it should still reach the video surface.
@interface PSRateOverlay:TopLeftView @end
@implementation PSRateOverlay
- (NSView *)hitTest:(NSPoint)point {return nil;}
@end
@interface VideoView:NSView
@property(copy) void(^onDoubleClick)(void);
@end
@implementation VideoView
- (CALayer *)makeBackingLayer{return [CAMetalLayer layer];}
- (void)setFrameSize:(NSSize)size{
    CAMetalLayer *m=self.wantsLayer?(CAMetalLayer *)self.layer:nil;
    CGSize saved=m.drawableSize;[super setFrameSize:size];
    if(m && saved.width>0 && saved.height>0)m.drawableSize=saved;
}
- (BOOL)mouseDownCanMoveWindow{return NO;}
- (void)mouseDown:(NSEvent *)e{ if(e.clickCount==2 && self.onDoubleClick)self.onDoubleClick(); }
- (BOOL)acceptsFirstMouse:(NSEvent *)e{return YES;}
@end

// Real NSButtons keep keyboard and VoiceOver support, with compact player styling.
@interface PillButton : NSButton
@property(nonatomic) unsigned bg,fg;
@property(nonatomic) CGFloat radius;
@property(nonatomic,copy) NSString *symbol;
@property(nonatomic) BOOL hovered;
- (void)style:(unsigned)bg text:(unsigned)fg;
@end
@implementation PillButton {
    NSTrackingArea *_tracking;
}
- (void)style:(unsigned)bg text:(unsigned)fg{_bg=bg;_fg=fg;self.needsDisplay=YES;}
- (void)updateTrackingAreas{
    if(_tracking)[self removeTrackingArea:_tracking];
    _tracking=[[NSTrackingArea alloc]initWithRect:NSZeroRect options:NSTrackingMouseEnteredAndExited|NSTrackingActiveInActiveApp|NSTrackingInVisibleRect owner:self userInfo:nil];
    [self addTrackingArea:_tracking];[super updateTrackingAreas];
}
- (void)mouseEntered:(NSEvent *)e{_hovered=YES;self.needsDisplay=YES;}
- (void)mouseExited:(NSEvent *)e{_hovered=NO;self.needsDisplay=YES;}
- (void)resetCursorRects{[self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];}
- (void)drawRect:(NSRect)dirty{
    NSRect box=self.bounds;
    NSColor *base=hex(_bg);
    if(!self.enabled)base=[base blendedColorWithFraction:.55 ofColor:hex(0x12171e)];
    if(self.highlighted)base=[base blendedColorWithFraction:.17 ofColor:NSColor.blackColor];
    else if(_hovered)base=[base blendedColorWithFraction:.09 ofColor:NSColor.whiteColor];
    [base setFill]; [[NSBezierPath bezierPathWithRoundedRect:box xRadius:_radius yRadius:_radius] fill];
    NSDictionary *attrs=@{NSForegroundColorAttributeName:self.enabled?hex(_fg):hex(0x617081),NSFontAttributeName:self.font};
    NSSize t=[self.title sizeWithAttributes:attrs];
    NSImage *image=_symbol?[NSImage imageWithSystemSymbolName:_symbol accessibilityDescription:self.toolTip]:nil;
    CGFloat icon=image?16:0;
    CGFloat gap=(icon&&t.width)?6:0;
    CGFloat x=round((box.size.width-icon-gap-t.width)/2);
    if(image){
        NSImage *copy=[image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[hex(_fg)]]];
        CGFloat scale=MIN(16./copy.size.width,16./copy.size.height);
        NSRect dest=r(x+(16-copy.size.width*scale)/2, (box.size.height-copy.size.height*scale)/2,copy.size.width*scale,copy.size.height*scale);
        [copy drawInRect:dest fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    [self.title drawAtPoint:NSMakePoint(x+icon+gap,round((box.size.height-t.height)/2)) withAttributes:attrs];
}
@end
static PillButton *button(NSView *view,NSString *title,NSString *symbol,id target,SEL action){
    PillButton *b=[[PillButton alloc]initWithFrame:NSZeroRect];
    [b setButtonType:NSButtonTypeMomentaryChange];b.bordered=NO;
    b.target=target;b.action=action;b.symbol=symbol;b.title=title;
    b.font=font(13,NSFontWeightMedium); b.radius=9;[b style:0x242932 text:0xe6ebf5];
    [view addSubview:b];return b;
}

@interface Choices:TopLeftView
@property(nonatomic) NSInteger selected;
@property(nonatomic) BOOL horizontal;
- (void)enable:(BOOL)enabled;
@property(nonatomic,copy) void(^changed)(void);
- (instancetype)initWithParent:(NSView *)p title:(NSString *)title values:(NSArray *)values;
@end
@implementation Choices{
    NSArray<PillButton *> *_buttons;
    NSString *_title;
    NSTextField *_heading;
    NSView *_plate;
}
- (instancetype)initWithParent:(NSView *)p title:(NSString *)title values:(NSArray *)values{
    if(!(self=[super initWithFrame:NSZeroRect]))return nil;
    [p addSubview:self];
    _title=[title copy];
    _heading=label(self,title,12,NSFontWeightMedium,0xaab5c4);
    _plate=[TopLeftView new];_plate.wantsLayer=YES;
    _plate.layer.backgroundColor=hex(0x0b0e14).CGColor;_plate.layer.cornerRadius=10;
    _plate.layer.borderColor=hex(0x282f39).CGColor;_plate.layer.borderWidth=1;
    [self addSubview:_plate];
    NSMutableArray *array=[NSMutableArray array];
    for(NSString *s in values){
        PillButton *b=button(_plate,s,nil,self,@selector(choose:));b.radius=7;b.tag=array.count;b.font=font(12.5,NSFontWeightMedium);
        [array addObject:b];
    }
    _buttons=array;self.selected=0;return self;
}
- (void)setSelected:(NSInteger)s{
    _selected=s;
    for(PillButton *b in _buttons){
        BOOL on=(b.tag==s);
        [b style:on?0x223b3f:0x0b0e14 text:on?0x89f1e4:0x99a4b3];
        b.accessibilityLabel=[NSString stringWithFormat:@"%@ %@%@",_title,b.title,on?@" 已选":@""];
    }
}
- (void)enable:(BOOL)enabled{
    for(PillButton *b in _buttons){b.enabled=enabled;b.needsDisplay=YES;}
    _heading.textColor=hex(enabled?0xaab5c4:0x6e7784);
}
- (void)choose:(PillButton *)b{
    if(_selected==b.tag || !b.enabled)return;
    self.selected=b.tag; if(self.changed)self.changed();
}
- (void)layout{
    [super layout];CGFloat w=self.bounds.size.width;
    CGFloat inset=_horizontal?62:0;
    _heading.frame=_horizontal?r(1,8,58,22):r(1,0,w-2,19);
    _plate.frame=r(inset,_horizontal?0:23,w-inset,38);
    CGFloat seg=(w-inset-8)/_buttons.count;
    for(PillButton *b in _buttons)b.frame=r(4+seg*b.tag,4,seg,30);
}
@end


static TopLeftView *surface(NSView *parent, unsigned color,CGFloat corner){
    TopLeftView *s=[TopLeftView new];s.wantsLayer=YES;
    s.layer.backgroundColor=hex(color).CGColor;s.layer.cornerRadius=corner;s.layer.masksToBounds=YES;
    [parent addSubview:s];return s;
}
static NSTextField *bodyLabel(NSView *v,NSString *s,CGFloat size,unsigned tint){
    NSTextField *l=label(v,s,size,NSFontWeightRegular,tint);
    l.maximumNumberOfLines=0;l.lineBreakMode=NSLineBreakByWordWrapping;l.cell.wraps=YES;
    return l;
}
static NSTextField *input(NSView *v,BOOL secret,NSString *placeholder,NSString *spoken){
    NSTextField *t=secret?[NSSecureTextField new]:[NSTextField new];
    t.bezeled=NO;t.bordered=NO;t.drawsBackground=NO;
    t.font=[NSFont monospacedSystemFontOfSize:14 weight:NSFontWeightRegular];t.textColor=hex(0xf0f4fa);
    t.placeholderAttributedString=[[NSAttributedString alloc]initWithString:placeholder attributes:@{
        NSForegroundColorAttributeName:hex(0x788798),NSFontAttributeName:font(13,NSFontWeightRegular)}];
    t.cell.usesSingleLineMode=YES;t.cell.scrollable=YES;t.focusRingType=NSFocusRingTypeNone;
    t.accessibilityLabel=spoken;[v addSubview:t];return t;
}
@interface PSField:TopLeftView
@property(nonatomic,strong) NSTextField *text;
- (instancetype)initIn:(NSView *)parent title:(NSString *)caption hint:(NSString *)hint secret:(BOOL)secret;
- (void)highlight:(BOOL)on;
@end
@implementation PSField{
    TopLeftView *_border;
    NSTextField *_caption;
}
- (instancetype)initIn:(NSView *)parent title:(NSString *)caption hint:(NSString *)hint secret:(BOOL)secret{
    if(!(self=[super initWithFrame:NSZeroRect]))return nil;[parent addSubview:self];
    _caption=label(self,caption,12.5,NSFontWeightMedium,0xced5de);
    _border=surface(self,0x10151d,9);
    _border.layer.borderWidth=1;
    _text=input(_border,secret,hint,caption);[self highlight:NO];
    return self;
}
- (void)highlight:(BOOL)on{_border.layer.borderColor=hex(on?0x68dccc:0x323945).CGColor;}
- (void)layout{
    [super layout];CGFloat w=self.bounds.size.width;
    _caption.frame=r(0,0,w,19);_border.frame=r(0,25,w,40);_text.frame=r(10,10,w-20,21);
}
@end
static NSImageView *symbolView(NSView *parent, NSString *symbol, unsigned color){
    NSImageView *icon=[[NSImageView alloc]initWithFrame:NSZeroRect];
    icon.image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    icon.imageScaling=NSImageScaleProportionallyUpOrDown;
    icon.contentTintColor=hex(color);[parent addSubview:icon];return icon;
}
static void linkStyle(PillButton *b){
    [b style:0x1b212b text:0x7ce1d4];b.radius=5;b.font=font(12,NSFontWeightMedium);
}
static void primary(PillButton *b){
    [b style:0x76e4d0 text:0x102724];b.radius=10;b.font=font(14,NSFontWeightSemibold);
}
static void textAction(PillButton *b,NSString *title,NSString *symbol){
    b.title=title;b.symbol=symbol;b.needsDisplay=YES;
}
static void openManual(){
    NSURL *u=[NSBundle.mainBundle URLForResource:@"使用说明" withExtension:@"html"];
    if(u)[NSWorkspace.sharedWorkspace openURL:u];
}

