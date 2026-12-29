// Native connection guide. Kept outside the video and its FPS measurements.
static void PSGuideType(NSString *title,NSPoint point,NSFont *face,NSColor *ink){
    NSDictionary *attributes=@{NSFontAttributeName:face,NSForegroundColorAttributeName:ink};
    NSSize size=[title sizeWithAttributes:attributes];
    [title drawAtPoint:NSMakePoint(round(point.x-size.width/2),round(point.y-size.height/2)) withAttributes:attributes];
}
static void PSGuideSymbol(NSString *name,NSRect box,NSColor *color){
    NSImage *source=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    if(!source)return;
    NSImage *image=[source imageWithSymbolConfiguration:
        [[NSImageSymbolConfiguration configurationWithPointSize:30 weight:NSFontWeightMedium]
          configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[color]]]];
    NSSize size=image.size;
    if(!size.width||!size.height)return;
    CGFloat scale=MIN(NSWidth(box)/size.width,NSHeight(box)/size.height);
    [image drawInRect:r(NSMidX(box)-size.width*scale/2,NSMidY(box)-size.height*scale/2,
                        size.width*scale,size.height*scale)
              fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
}
@interface PSConnectionMap : TopLeftView
@property(nonatomic) BOOL wired;
@end
@implementation PSConnectionMap
- (instancetype)initWithFrame:(NSRect)frame{
    if((self=[super initWithFrame:frame])){
        [self setAccessibilityElement:YES];self.accessibilityRole=NSAccessibilityImageRole;
    }
    return self;
}
- (NSView *)hitTest:(NSPoint)p{return nil;}
- (void)setWired:(BOOL)wired{
    _wired=wired;self.needsDisplay=YES;
    self.accessibilityLabel=wired?@"PS5 用 HDMI 接采集卡，采集卡用 USB 接 Mac。":
        @"PS5 和 Mac 用网线或 Wi-Fi 连到同一个路由器。";
}
- (void)drawRect:(NSRect)dirty{
    CGFloat w=NSWidth(self.bounds),h=NSHeight(self.bounds),y=h-77;
    NSColor *night=hex(0x080e19);
    NSGradient *g=[[NSGradient alloc]initWithColorsAndLocations:[night colorWithAlphaComponent:0],0.,
        [night colorWithAlphaComponent:.69],.45,[night colorWithAlphaComponent:.96],1.,nil];
    [g drawFromPoint:NSMakePoint(0,0) toPoint:NSMakePoint(0,h) options:0];
    CGFloat spacing=MIN(238.,floor(w*.312));
    NSArray *names=@[@"gamecontroller",_wired?@"rectangle.connected.to.line.below":@"wifi.router",@"laptopcomputer"];
    NSArray *titles=@[@"PS5",_wired?@"采集卡":@"同一路由器",@"Mac"];
    for(int i=0;i<3;i++){
        CGFloat x=round(w/2)+(i-1)*spacing;
        PSGuideSymbol(names[i],r(x-23,y-17,46,34),hex(i==1?0x87efdb:0xf0f6fc));
        PSGuideType(titles[i],NSMakePoint(x,y+36),font(14,NSFontWeightSemibold),hex(0xf4f6fa));
        if(i<2){
            CGFloat a=x+39,b=x+spacing-39;
            NSBezierPath *path=[NSBezierPath bezierPath];path.lineWidth=1.25;path.lineCapStyle=NSLineCapStyleRound;
            [path moveToPoint:NSMakePoint(a,y+5)];[path lineToPoint:NSMakePoint(b,y+5)];
            [path moveToPoint:NSMakePoint(b-5,y)];[path lineToPoint:NSMakePoint(b,y+5)];
            [path lineToPoint:NSMakePoint(b-5,y+10)];
            [[hex(0xa4e9df) colorWithAlphaComponent:.76]setStroke];[path stroke];
            [[hex(0x91e8d7) colorWithAlphaComponent:.95]setFill];
            [[NSBezierPath bezierPathWithOvalInRect:r(a-2,y+3,4,4)]fill];
            PSGuideType(_wired?(i?@"USB":@"HDMI"):@"网线或 Wi-Fi",
                        NSMakePoint((a+b)*.5,y-11),font(12,NSFontWeightMedium),hex(0xd2e4eb));
        }
    }
}
@end

@interface PSSetupSteps : TopLeftView
@property(nonatomic) PSSetupStep step;
@end
@implementation PSSetupSteps
- (void)setStep:(PSSetupStep)step{
    _step=step;self.needsDisplay=YES;self.accessibilityElement=YES;
    self.accessibilityRole=NSAccessibilityStaticTextRole;
    self.accessibilityLabel=[NSString stringWithFormat:@"第 %ld 步，共 3 步。%@",(long)step+1,
        (@[@"查找主机",@"确认账号",@"配对"])[step]];
}
- (void)drawRect:(NSRect)rect{
    CGFloat width=NSWidth(self.bounds),step=(width-54)/2;
    for(int i=0;i<3;i++){
        CGFloat x=round(i*step);
        unsigned tint=i<=_step?0x8cebd7:0x9baabb;
        NSRect circle=r(x,3,20,20);
        [hex(i==_step?0x85e5d3:(i<_step?0x224740:0x2c3542)) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:circle] fill];
        if(i<_step)PSGuideSymbol(@"checkmark",NSInsetRect(circle,4.5,4.5),hex(tint));
        else PSGuideType([NSString stringWithFormat:@"%d",i+1],NSMakePoint(x+10,13),
                         font(11.5,NSFontWeightSemibold),hex(i==_step?0x132d2b:tint));
        NSString *title=(@[@"主机",@"账号",@"配对"])[i];
        PSGuideType(title,NSMakePoint(x+41,13),font(13,i==_step?NSFontWeightSemibold:NSFontWeightMedium),hex(tint));
        if(i!=2){
            [hex(i<_step?0x4d9184:0x394352)setFill];NSRectFill(r(x+66,13,MAX(0,step-78),1));
        }
    }
}
@end

@interface PSGuideRow:TopLeftView
- (void)showSymbol:(NSString *)symbol title:(NSString *)title note:(NSString *)note;
@end
@implementation PSGuideRow{
    NSImageView *_icon;
    NSTextField *_heading,*_note;
}
- (instancetype)initWithFrame:(NSRect)frame{
    if(!(self=[super initWithFrame:frame]))return nil;
    _icon=symbolView(self,@"circle",0x86e8d5);
    _heading=label(self,@"",14,NSFontWeightSemibold,0xeaf0f8);
    _note=bodyLabel(self,@"",12.5,0xabbacb);
    return self;
}
- (void)showSymbol:(NSString *)symbol title:(NSString *)title note:(NSString *)note{
    _icon.image=[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:nil];
    _heading.stringValue=title;_note.stringValue=note;_note.toolTip=note;
    self.hidden=NO;
}
- (void)layout{
    [super layout];
    CGFloat w=NSWidth(self.bounds);
    _icon.frame=r(0,1,22,20);
    _heading.frame=r(33,0,w-33,21);
    _note.frame=r(33,24,w-33,37);
}
@end

