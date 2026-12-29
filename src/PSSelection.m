#import "PSConsole.h"

static NSString *normalized(NSString *raw){
    if(!raw.length)return @"";
    NSString *value=[[[raw lowercaseString] stringByReplacingOccurrencesOfString:@":" withString:@""]
        stringByReplacingOccurrencesOfString:@"-" withString:@""];
    if(value.length!=12 || [value isEqual:@"000000000000"] ||
       [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"].invertedSet].location!=NSNotFound)return @"";
    return value;
}
NSArray<PSConsole *> *PSConsoleCandidates(NSArray<PSConsole *> *list,PSConsole *paired){
    NSString *known=normalized(paired.identifier);
    NSMutableArray *eligible=[NSMutableArray array];
    for(PSConsole *host in list){
        if(!PSPrivateAddress(host.host))continue;
        if(!paired){[eligible addObject:host];continue;}
        NSString *identity=normalized(host.identifier);
        if(known.length&&identity.length){
            if([identity isEqual:known])[eligible addObject:host];
        }else if([host.host isEqual:paired.host])[eligible addObject:host];
    }
    return eligible;
}
BOOL PSCanReuseAddress(NSArray<PSConsole *> *list,PSConsole *paired){
    if(!PSPrivateAddress(paired.host))return NO;
    for(PSConsole *host in list){
        if([host.host isEqual:paired.host] && normalized(host.identifier).length &&
           normalized(paired.identifier).length && ![normalized(host.identifier) isEqual:normalized(paired.identifier)])return NO;
    }
    return YES;
}
