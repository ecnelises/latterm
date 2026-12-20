#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Top-level window arrangement keys (defined in PseudoTerminal.m).
extern NSString *const TERMINAL_ARRANGEMENT_TABS;

// Tab arrangement keys (defined in PTYTab.m).
extern NSString *const TAB_ARRANGEMENT_ROOT;
extern NSString *const TAB_ARRANGEMENT_VIEW_TYPE;
extern NSString *const TAB_ARRANGEMENT_SESSION;
extern NSString *const SUBVIEWS;
extern NSString *const VIEW_TYPE_SPLITTER;
extern NSString *const VIEW_TYPE_SESSIONVIEW;
extern NSString *const TAB_ARRANGEMENT_SPLITTER_FRAME;
extern NSString *const TAB_ARRANGEMENT_SPLITTER_ID;
extern NSString *const TAB_ARRANGEMENT_SESSIONVIEW_FRAME;
extern NSString *const SPLITTER_IS_VERTICAL;
extern NSString *const TAB_ARRANGEMENT_TMUX_WINDOW_PANE;
extern NSString *const TAB_ARRANGEMENT_ID;
extern NSString *const TAB_X;
extern NSString *const TAB_Y;
extern NSString *const TAB_WIDTH;
extern NSString *const TAB_HEIGHT;

extern NSString *const TAB_ARRANGEMENT_IS_ACTIVE;
extern NSString *const TAB_ARRANGEMENT_IS_MAXIMIZED;
extern NSString *const TAB_ARRANGEMENT_TITLE_OVERRIDE;
extern NSString *const TAB_GUID;

// Session arrangement keys (defined in PTYSession.m).
extern NSString *const SESSION_ARRANGEMENT_BOOKMARK;
extern NSString *const SESSION_ARRANGEMENT_TMUX_TAB_COLOR;
extern NSString *const SESSION_ARRANGEMENT_FONT_OVERRIDES;
extern NSString *const SESSION_ARRANGEMENT_KEYBOARD_MAP_OVERRIDES;
extern NSString *const SESSION_ARRANGEMENT_OVERRIDDEN_FIELDS;
extern NSString *const iTermTmuxTabColorNone;
extern NSString *const SESSION_ARRANGEMENT_PROGRAM;
extern NSString *const SESSION_ARRANGEMENT_ENVIRONMENT;
extern NSString *const SESSION_ARRANGEMENT_IS_UTF_8;
extern NSString *const SESSION_ARRANGEMENT_SUBSTITUTIONS;
extern NSString *const SESSION_ARRANGEMENT_SERVER_PID;
extern NSString *const SESSION_ARRANGEMENT_TTY;
extern NSString *const SESSION_ARRANGEMENT_LIVE_SESSION;
extern NSString *const SESSION_ARRANGEMENT_IS_TMUX_GATEWAY;
extern NSString *const SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_NAME;
extern NSString *const SESSION_ARRANGEMENT_TMUX_GATEWAY_SESSION_ID;
extern NSString *const SESSION_ARRANGEMENT_TMUX_DCS_ID;
extern NSString *const SESSION_ARRANGEMENT_CONDUCTOR;
extern NSString *const SESSION_ARRANGEMENT_WORKGROUP;
extern NSString *const SESSION_ARRANGEMENT_AUTOLOG_FILENAME;
extern NSString *const SESSION_ARRANGEMENT_SERVER_DICT;
extern NSString *const SESSION_ARRANGEMENT_TMUX_PANE;
extern NSString *const SESSION_ARRANGEMENT_GUID;
extern NSString *const SESSION_UNIQUE_ID;
extern NSString *const SESSION_ARRANGEMENT_STABLE_ID;
extern NSString *const SESSION_ARRANGEMENT_CONTENTS;
extern NSString *const SESSION_ARRANGEMENT_WORKING_DIRECTORY;

// Keys inside the SESSION_ARRANGEMENT_PROGRAM dictionary.
extern NSString *const kProgramType;
extern NSString *const kProgramCommand;
extern NSString *const kCustomShell;
extern NSString *const kProgramTypeCommand;
extern NSString *const kProgramTypeShellLauncher;
extern NSString *const kProgramTypeCustomShell;

NS_ASSUME_NONNULL_END
