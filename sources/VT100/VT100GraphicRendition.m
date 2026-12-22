//
//  VT100GraphicRendition.m
//  iTerm2
//
//  Created by George Nachman on 3/19/25.
//

#import "VT100GraphicRendition.h"
#import "iTermParser.h"

void VT100GraphicRenditionInitialize(VT100GraphicRendition *rendition) {
    memset(rendition, 0, sizeof(*rendition));
    rendition->fgColorCode = ALTSEM_DEFAULT;
    rendition->fgColorMode = ColorModeAlternate;
    rendition->bgColorCode = ALTSEM_DEFAULT;
    rendition->bgColorMode = ColorModeAlternate;
}

// The actual spec for this is called ITU T.416-199303
// You can download it for free! If you prefer to spend money, ISO/IEC 8613-6
// is supposedly the same thing.
//
// Here's a sad story about CSI 38:2, which is used to do 24-bit color.
//
// Lots of terminal emulators, iTerm2 included, misunderstood the spec. That's
// easy to understand if you read it, which I can't recommend doing unless
// you're looking for inspiration for your next Bulwer-Lytton Fiction Contest
// entry.
//
// See issue 6377 for more context.
//
// Ignoring color types we don't support like CMYK, the spec says to do this:
// CSI 38:2:[color space]:[red]:[green]:[blue]:[unused]:[tolerance]:[tolerance colorspace]
//
// Everything after [blue] is optional. Values are decimal numbers in 0...255.
//
// Unfortunately, what was implemented for a long time was this:
// CSI 38:2:[red]:[green]:[blue]:[unused]:[tolerance]:[tolerance colorspace]
//
// And for xterm compatibility, the following was also accepted:
// CSI 38;2;[red];[green];[blue]
//
// The New Order
// -------------
// Tolerance never did anything, so we'll accept this non-standards compliant
// code, which people use:
// CSI 38:2:[red]:[green]:[blue]
//
// As well as the following forms:
// CSI 38:2:[colorspace]:[red]:[green]:[blue]
// CSI 38:2:[colorspace]:[red]:[green]:[blue]:<one or more additional colon-delimited arguments, all ignored>
// CSI 38;2;[red];[green];[blue]   // Notice semicolons in place of colons here
//
// Keep the encodings in TerminalRenditionCodes.swift in sync.
VT100TerminalColorValue VT100TerminalColorValueFromCSI(CSIParam *csi, int *index) {
    const int i = *index;
    int subs[VT100CSISUBPARAM_MAX];
    const int numberOfSubparameters = iTermParserGetAllCSISubparametersForParameter(csi, i, subs);
    if (numberOfSubparameters > 0) {
        // Preferred syntax using colons to delimit subparameters
        if (numberOfSubparameters >= 2 && subs[0] == 5) {
            // CSI 38:5:P m
            return (VT100TerminalColorValue){
                .red = subs[1],
                .green = 0,
                .blue = 0,
                .mode = ColorModeNormal
            };
        }
        if (numberOfSubparameters >= 4 && subs[0] == 2) {
            // 24-bit color
            if (numberOfSubparameters >= 5) {
                // Spec-compliant. Likely rarely used in 2017.
                // CSI 38:2:colorspace:R:G:B m
                // TODO: Respect the color space argument. See ITU-T Rec. T.414,
                // but good luck actually finding the colour space IDs.
                return (VT100TerminalColorValue){
                    .red = subs[2],
                    .green = subs[3],
                    .blue = subs[4],
                    .mode = ColorMode24bit
                };
            }
            // Misinterpretation compliant.
            // CSI 38:2:R:G:B m  <- misinterpretation compliant
            return (VT100TerminalColorValue) {
                .red = subs[1],
                .green = subs[2],
                .blue = subs[3],
                .mode = ColorMode24bit
            };
        }
        if (numberOfSubparameters >= 7 && subs[0] == 12) {
            // iTerm2 extension: dual-mode 24-bit color (light variant first,
            // dark variant second). Colon-form only.
            // CSI 38:12:Rl:Gl:Bl:Rd:Gd:Bd m
            return (VT100TerminalColorValue) {
                .red = subs[1],
                .green = subs[2],
                .blue = subs[3],
                .mode = ColorMode24bit,
                .hasDarkVariant = YES,
                .redDark = subs[4],
                .greenDark = subs[5],
                .blueDark = subs[6],
            };
        }
        if (numberOfSubparameters >= 3 && subs[0] == 13) {
            // iTerm2 extension: dual-mode indexed color (light first, dark
            // second). Colon-form only.
            // CSI 38:13:Nl:Nd m
            return (VT100TerminalColorValue) {
                .red = subs[1],
                .green = 0,
                .blue = 0,
                .mode = ColorModeNormal,
                .hasDarkVariant = YES,
                .redDark = subs[2],
                .greenDark = 0,
                .blueDark = 0,
            };
        }
        return (VT100TerminalColorValue) {
            .red = -1,
            .green = -1,
            .blue = -1,
            .mode = ColorMode24bit
        };
    }
    if (csi->count - i >= 3 && csi->p[i + 1] == 5) {
        // For 256-color mode (indexed) use this for the foreground:
        // CSI 38;5;N m
        // where N is a value between 0 and 255. See the colors described in screen_char_t
        // in the comments for fgColorCode.
        *index += 2;
        return (VT100TerminalColorValue) {
            .red = csi->p[i + 2],
            .green = 0,
            .blue = 0,
            .mode = ColorModeNormal
        };
    }
    if (csi->count - i >= 5 && csi->p[i + 1] == 2) {
        // CSI 38;2;R;G;B m
        // Hack for xterm compatibility
        // 24-bit color support
        *index += 4;
        return (VT100TerminalColorValue) {
            .red = csi->p[i + 2],
            .green = csi->p[i + 3],
            .blue = csi->p[i + 4],
            .mode = ColorMode24bit
        };
    }
    return (VT100TerminalColorValue) {
        .red = -1,
        .green = -1,
        .blue = -1,
        .mode = ColorMode24bit
    };
}

iTermDualModeColor VT100GraphicRenditionDualModeFg(const VT100GraphicRendition *r) {
    if (r->reversed) {
        if (!r->hasDualModeBg) {
            return (iTermDualModeColor){ 0 };
        }
        return (iTermDualModeColor){
            .valid = YES,
            .light = { .red = r->bgColorCode, .green = r->bgGreen, .blue = r->bgBlue, .mode = r->bgColorMode },
            .dark = { .red = r->bgDarkColorCode, .green = r->bgDarkGreen, .blue = r->bgDarkBlue, .mode = r->bgDarkColorMode },
        };
    }
    if (!r->hasDualModeFg) {
        return (iTermDualModeColor){ 0 };
    }
    return (iTermDualModeColor){
        .valid = YES,
        .light = { .red = r->fgColorCode, .green = r->fgGreen, .blue = r->fgBlue, .mode = r->fgColorMode },
        .dark = { .red = r->fgDarkColorCode, .green = r->fgDarkGreen, .blue = r->fgDarkBlue, .mode = r->fgDarkColorMode },
    };
}

iTermDualModeColor VT100GraphicRenditionDualModeBg(const VT100GraphicRendition *r) {
    if (r->reversed) {
        if (!r->hasDualModeFg) {
            return (iTermDualModeColor){ 0 };
        }
        return (iTermDualModeColor){
            .valid = YES,
            .light = { .red = r->fgColorCode, .green = r->fgGreen, .blue = r->fgBlue, .mode = r->fgColorMode },
            .dark = { .red = r->fgDarkColorCode, .green = r->fgDarkGreen, .blue = r->fgDarkBlue, .mode = r->fgDarkColorMode },
        };
    }
    if (!r->hasDualModeBg) {
        return (iTermDualModeColor){ 0 };
    }
    return (iTermDualModeColor){
        .valid = YES,
        .light = { .red = r->bgColorCode, .green = r->bgGreen, .blue = r->bgBlue, .mode = r->bgColorMode },
        .dark = { .red = r->bgDarkColorCode, .green = r->bgDarkGreen, .blue = r->bgDarkBlue, .mode = r->bgDarkColorMode },
    };
}

void VT100GraphicRenditionUpdateForeground(const VT100GraphicRendition *rendition,
                                           BOOL applyReverse,
                                           BOOL protectedMode,
                                           screen_char_t *c) {
    BOOL applyDualMode = NO;
    if (applyReverse) {
        if (rendition->reversed) {
            if (rendition->bgColorMode == ColorModeAlternate &&
                rendition->bgColorCode == ALTSEM_DEFAULT) {
                c->foregroundColor = ALTSEM_REVERSED_DEFAULT;
            } else {
                c->foregroundColor = rendition->bgColorCode;
            }
            c->fgGreen = rendition->bgGreen;
            c->fgBlue = rendition->bgBlue;
            c->foregroundColorMode = rendition->bgColorMode;
            applyDualMode = rendition->hasDualModeBg;
        } else {
            c->foregroundColor = rendition->fgColorCode;
            c->fgGreen = rendition->fgGreen;
            c->fgBlue = rendition->fgBlue;
            c->foregroundColorMode = rendition->fgColorMode;
            applyDualMode = rendition->hasDualModeFg;
        }
        c->image = NO;
        c->virtualPlaceholder = NO;
    } else {
        c->foregroundColor = rendition->fgColorCode;
        c->fgGreen = rendition->fgGreen;
        c->fgBlue = rendition->fgBlue;
        c->foregroundColorMode = rendition->fgColorMode;
        applyDualMode = rendition->hasDualModeFg;
    }
    if (applyDualMode) {
        c->foregroundColorMode = ColorModeExternal;
    }
    c->bold = rendition->bold;
    c->faint = rendition->faint;
    c->italic = rendition->italic;
    c->underline = rendition->underline;
    c->strikethrough = rendition->strikethrough;
    ScreenCharSetUnderlineStyle(c, rendition->underlineStyle);
    c->blink = rendition->blink;
    c->invisible = rendition->invisible;
    c->image = NO;
    c->virtualPlaceholder = NO;
    c->inverse = rendition->reversed;
    c->guarded = protectedMode;
    c->rtlStatus = RTLStatusUnknown;
    c->unused = 0;
}

void VT100GraphicRenditionUpdateBackground(const VT100GraphicRendition *rendition,
                                           BOOL applyReverse,
                                           screen_char_t *c) {
    if (applyReverse) {
        if (rendition->reversed) {
            if (rendition->fgColorMode == ColorModeAlternate &&
                rendition->fgColorCode == ALTSEM_DEFAULT) {
                c->backgroundColor = ALTSEM_REVERSED_DEFAULT;
            } else {
                c->backgroundColor = rendition->fgColorCode;
            }
            c->bgGreen = rendition->fgGreen;
            c->bgBlue = rendition->fgBlue;
            c->backgroundColorMode = rendition->fgColorMode;
            if (rendition->hasDualModeFg) {
                c->backgroundColorMode = ColorModeExternal;
            }
        } else {
            c->backgroundColor = rendition->bgColorCode;
            c->bgGreen = rendition->bgGreen;
            c->bgBlue = rendition->bgBlue;
            c->backgroundColorMode = rendition->bgColorMode;
            if (rendition->hasDualModeBg) {
                c->backgroundColorMode = ColorModeExternal;
            }
        }
    } else {
        c->backgroundColor = rendition->bgColorCode;
        c->bgGreen = rendition->bgGreen;
        c->bgBlue = rendition->bgBlue;
        c->backgroundColorMode = rendition->bgColorMode;
        if (rendition->hasDualModeBg) {
            c->backgroundColorMode = ColorModeExternal;
        }
    }
}

