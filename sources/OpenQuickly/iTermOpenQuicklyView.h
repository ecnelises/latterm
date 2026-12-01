#import <Cocoa/Cocoa.h>
#import "SolidColorView.h"

@class iTermOpenQuicklyTextField;

// Flipped so the search field stays at the top as the result list grows.
@interface iTermOpenQuicklyView : SolidColorView
@property(nonatomic, readonly) iTermOpenQuicklyTextField *queryField;
@property(nonatomic, readonly) NSTableView *resultsTable;
@property(nonatomic, readonly) NSScrollView *resultsScrollView;
@property(nonatomic, readonly) NSButton *clearButton;
@end
