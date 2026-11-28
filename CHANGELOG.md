
# Table of Contents

1.  [Version 0.99.12.7 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-28 Sat]</span></span>](#orgd10788f)
2.  [Version 0.99.12.6 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-27 Fri]</span></span>](#org598afae)
3.  [Version 0.99.12.5 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-26 Thu]</span></span>](#org948d206)
4.  [Version 0.99.12.4 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-26 Thu]</span></span>](#org852d24b)
5.  [Version 0.99.12.3 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-25 Wed]</span></span>](#org2798a56)
6.  [Version 0.99.12.2 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-24 Tue]</span></span>](#orgc6ec0eb)
7.  [Version 0.99.12.1 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-24 Tue]</span></span>](#orgde560ce)
8.  [Version 0.99.12.0 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-21 Sat]</span></span>](#org704de4c)
9.  [Version 0.99.10.0 and 0.99.11.0](#org3108055)
10. [Version 0.99.9.0](#orgeb8e1a8)
11. [Version 0.99.8.7 <span class="timestamp-wrapper"><span class="timestamp">[2026-10-06 Tue]</span></span>](#org2063318)
12. [Version 0.99.8.6 <span class="timestamp-wrapper"><span class="timestamp">[2026-10-04 Sun]</span></span>](#org65e0312)
13. [Version 1.0.0](#org8451fbe)


<a id="orgd10788f"></a>

# Version 0.99.12.7 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-28 Sat]</span></span>

-   Show the detected terminal in undefined-key alerts and add terminal,
    renderer, curses, and platform details at the top of keybinding help.
-   Add detailed debug logging from raw key input through decoding and
    keybinding selection to make keyboard configuration easier to diagnose.
-   Let Ctrl-H and Ctrl-Backspace delete the previous word where distinguishable,
    while preserving ordinary Backspace deletion on Windows and for curses
    Backspace and raw DEL input.
-   Fix coverage configuration and duplicate shared-example warnings in tests.


<a id="org598afae"></a>

# Version 0.99.12.6 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-27 Fri]</span></span>

-   Keybindings help&mdash;and several other modal screens&mdash;don’t own a popup
    window. The fix now falls back to the normal input window for those
    screens


<a id="org948d206"></a>

# Version 0.99.12.5 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-26 Thu]</span></span>

-   fix losing of cursor in popups during scrolling.


<a id="org852d24b"></a>

# Version 0.99.12.4 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-26 Thu]</span></span>

-   further tweaks to terminal background restore manifested in Windows terminal


<a id="org2798a56"></a>

# Version 0.99.12.3 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-25 Wed]</span></span>

-   fixed failure of full-width background for certain messages to output.


<a id="orgc6ec0eb"></a>

# Version 0.99.12.2 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-24 Tue]</span></span>

-   fixed errant bracketed-paste code leak in Windows


<a id="orgde560ce"></a>

# Version 0.99.12.1 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-24 Tue]</span></span>

-   Install the patched curses binding automatically through fatty-curses;
    no separate fork installation is needed for Windows suspension.
-   Restore normal colors, line breaks, and wrapping for external Windows
    commands while Fatty is suspended.
-   Avoid printing a stray cursor-reset character when exiting on Windows.


<a id="org704de4c"></a>

# Version 0.99.12.0 <span class="timestamp-wrapper"><span class="timestamp">[2026-11-21 Sat]</span></span>

-   Improve Windows support, with all demo commands tested on Windows 11.
-   Complete Windows paths with backslashes, quoted filenames, and
    case-insensitive matching.
-   Recognize combined Control/Alt keyboard shortcuts while preserving
    AltGr text entry.
-   Improve Backspace, navigation, function-key, and numeric-keypad
    handling, including keypad Enter.
-   Detect truecolor support in Windows Terminal.
-   Fix missing or delayed Windows prompts and colors.
-   Fix Windows hangs during shell commands and shutdown.
-   Display Windows shell output containing accented characters without
    crashing.
-   Support terminal suspension with the patched Windows curses build;
    report clearly when suspension is unavailable.
-   Allow keyboard-only operation when mouse support is unavailable.
-   Include the Markdown demo files in the installed gem.
-   Require fat<sub>config</sub> 0.8.1 or later for Windows configuration paths.


<a id="org3108055"></a>

# Version 0.99.10.0 and 0.99.11.0

-   Rotate log files after 5M; keep 20
-   Add markdown<sub>now</sub> for immediate rendering of markdown to output.


<a id="orgeb8e1a8"></a>

# Version 0.99.9.0

Handle raw CSI sequences and extend keydefs.yml to handle them.

Fatty recognizes raw CSI navigation sequences, including modified
arrows, Home/End, Insert/Delete, and PageUp/PageDown. An unsupported
complete CSI sequence is reported as an undefined key, rather than


<a id="org2063318"></a>

# Version 0.99.8.7 <span class="timestamp-wrapper"><span class="timestamp">[2026-10-06 Tue]</span></span>

-   Recognize Backspace and Meta-Backspace when terminals send raw DEL (127),
    including FreeBSD's XFCE terminal, without requiring custom key definitions.
-   Preserve the forward Delete key and user-defined key mappings.


<a id="org65e0312"></a>

# Version 0.99.8.6 <span class="timestamp-wrapper"><span class="timestamp">[2026-10-04 Sun]</span></span>

-   Fix the truecolor display going blank after returning from an external command.
-   Add `clear_now` to clear and immediately redraw the output pane from a callback.


<a id="org8451fbe"></a>

# Version 1.0.0

Initial stable release.

-   Curses and truecolor renderers
-   Shell, output, prompt, menu, search, and progress sessions
-   Command-based terminal and session routing
-   Completion, autosuggestion, and history support
-   Status and alert displays
-   Modal workflows
-   Pager and scrolling modes
-   Resize handling
-   Configurable themes and key maps
