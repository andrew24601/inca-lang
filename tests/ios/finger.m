#include "finger.h"
#import <UIKit/UIKit.h>
@interface Finger : UITouch { @public CGPoint at, before; double when; }
@end
@implementation Finger
- (CGPoint)locationInView:(UIView *)v { return at; }
- (CGPoint)previousLocationInView:(UIView *)v { return before; }
- (NSTimeInterval)timestamp { return when; }
@end
@interface FakeKey : UIKey
@end
@implementation FakeKey
- (UIKeyboardHIDUsage)keyCode { return UIKeyboardHIDUsageKeyboardA; }
@end
@interface FakePress : UIPress
@end
@implementation FakePress
- (UIKey *)key { static FakeKey *key; return key ? key : (key = [FakeKey new]); }
@end
static Finger *a, *b;
static void put(Finger *f, double x, double y) { f->before = f->at; f->at = CGPointMake(x, y); f->when = CACurrentMediaTime(); }
void finger(int32_t step) {
  UIWindowScene *scene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
  // What a real finger would touch.
  UIView *v = [scene.windows.firstObject hitTest:CGPointMake(100, 100) withEvent:nil];
  if (!a) { a = [Finger new]; b = [Finger new]; }
  NSSet *one = [NSSet setWithObject:a], *two = [NSSet setWithObjects:a, b, nil];
  switch (step) {
    case 0: put(a, 100, 100); [v touchesBegan:one withEvent:nil]; break;
    case 1: put(a, 104, 103); [v touchesMoved:one withEvent:nil]; break;
    case 2: [v touchesEnded:one withEvent:nil]; break;
    case 3: put(a, 101, 101); [v touchesBegan:one withEvent:nil]; [v touchesEnded:one withEvent:nil]; break;
    case 4: put(a, 100, 200); [v touchesBegan:one withEvent:nil]; put(b, 200, 200); [v touchesBegan:[NSSet setWithObject:b] withEvent:nil]; break;
    case 5: case 6: case 7: case 8: put(a, 100 + (step - 4) * 20, 200); put(b, 200 + (step - 4) * 30, 200); [v touchesMoved:two withEvent:nil]; break;
    case 9: [v touchesEnded:[NSSet setWithObject:b] withEvent:nil]; put(a, 0, 0); [v touchesMoved:one withEvent:nil]; [v touchesEnded:one withEvent:nil]; break;
    case 10: { NSSet *keys = [NSSet setWithObject:[[FakePress new] autorelease]]; [v pressesBegan:keys withEvent:nil]; [v pressesEnded:keys withEvent:nil]; break; }
    case 11: {
      id wanted = [[[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:UIInterfaceOrientationMaskLandscapeRight] autorelease];
      [scene requestGeometryUpdateWithPreferences:wanted errorHandler:^(NSError *error) { NSLog(@"%@", error); }];
    }
  }
}
