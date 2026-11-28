# frozen_string_literal: true

require_relative "windows_keyboard"

module Fatty
  module Curses
    class EventSource
      MOUSE_SUPPORTED = ::Curses.respond_to?(:mousemask) && ::Curses.respond_to?(:getmouse)

      MOUSE_BSTATE_BUTTON_MAP = (if MOUSE_SUPPORTED
                                   {
                                     ::Curses::BUTTON1_PRESSED => :left_pressed,
                                     ::Curses::BUTTON1_RELEASED => :left_released,
                                     ::Curses::BUTTON1_CLICKED => :left_clicked,
                                     ::Curses::BUTTON1_DOUBLE_CLICKED => :left_double_clicked,
                                     ::Curses::BUTTON1_TRIPLE_CLICKED => :left_triple_clicked,

                                     ::Curses::BUTTON2_PRESSED => :middle_pressed,
                                     ::Curses::BUTTON2_RELEASED => :middle_released,
                                     ::Curses::BUTTON2_CLICKED => :middle_clicked,
                                     ::Curses::BUTTON2_DOUBLE_CLICKED => :middle_double_clicked,
                                     ::Curses::BUTTON2_TRIPLE_CLICKED => :middle_triple_clicked,

                                     ::Curses::BUTTON3_PRESSED => :right_pressed,
                                     ::Curses::BUTTON3_RELEASED => :right_released,
                                     ::Curses::BUTTON3_CLICKED => :right_clicked,
                                     ::Curses::BUTTON3_DOUBLE_CLICKED => :right_double_clicked,
                                     ::Curses::BUTTON3_TRIPLE_CLICKED => :right_triple_clicked
                                   }
                                 else
                                   {}
      end).freeze

      SCROLL_UP_BSTATE = MOUSE_SUPPORTED ? ::Curses::BUTTON4_PRESSED : 0
      SCROLL_DOWN_BSTATE = 0x10000000
      MOUSE_MODIFIER_MASK = if MOUSE_SUPPORTED
        (
              ::Curses::BUTTON_CTRL |
              ::Curses::BUTTON_ALT |
              ::Curses::BUTTON_SHIFT)
      else
        0
      end

      ESCAPE_LOOKAHEAD_MS = 0

      BRACKETED_PASTE_START = "[200~"
      BRACKETED_PASTE_END   = "\e[201~"

      attr_reader :context, :key_decoder

      def initialize(context: Context.new, key_decoder: nil, poll_ms: 200, window_provider: nil)
        @context = context
        @window_provider = window_provider
        @key_decoder = key_decoder || KeyDecoder.new
        @poll_ms = poll_ms.to_i
        configure_input_polling!
        configure_key_modifiers!
      end

      def next_event
        pending_events.shift || read_event
      end

      def interrupt_pending?
        command = read_event(timeout_ms: 0)
        interrupted = interrupt_command?(command)

        pending_events << command if command && !interrupted
        interrupted
      end

      private

      # simplecov:disable

      def read_event(timeout_ms: @poll_ms)
        raw = read_raw(timeout_ms:)
        return unless raw

        if raw.is_a?(Fatty::MouseEvent)
          Command.session(:active, :key, event: raw)
        elsif raw.is_a?(Array) && raw.first == :paste
          # This :terminal_paste is a terminal bracketed-paste event, not an
          # editor paste action. Treat the pasted bytes as one insert
          # operation instead of decoding them as individual key events.
          Command.session(:active, :terminal_paste, text: raw.last)
        elsif (ev = @key_decoder.decode(raw))
          ev = apply_key_modifiers(ev, raw)
          Fatty.debug(
            :key_event,
            tag: :keyevent,
            raw: raw.inspect,
            key: ev.key,
            text: ev.text.inspect,
            ctrl: ev.ctrl?,
            meta: ev.meta?,
            shift: ev.shift?,
          )
          if ev.key == :resize
            Command.terminal(:resize)
          else
            Command.session(:active, :key, event: ev)
          end
        else
          Fatty.warn("undecoded input: #{raw.inspect}", tag: :input)
          nil
        end
      end

      def interrupt_command?(command)
        return false unless command&.action == :key

        event = command.payload[:event]
        return false unless event.is_a?(Fatty::KeyEvent)

        event.ctrl? && [:c, :g].include?(event.key)
      end

      def pending_events
        @pending_events ||= []
      end

      def window
        modal_window = @window_provider&.call
        if modal_window
          modal_window.keypad(true)
          modal_window
        else
          context.input_win
        end
      end

      def configure_input_polling!
        win = window
        return unless win

        # Make getch return nil periodically so Terminal can keep rendering,
        # which allows output to animate smoothly.
        win.timeout = @poll_ms if win.respond_to?(:timeout=)
      end

      # PDCurses chooses one modified keycode even when several modifiers are
      # held. Its separate flags retain the full chord for the last getch.
      def configure_key_modifiers!
        @pdc_key_modifiers = ::Curses::VERSION.start_with?("PDCurses") &&
                             ::Curses.respond_to?(:save_key_modifiers) &&
                             ::Curses.respond_to?(:get_key_modifiers)
        ::Curses.save_key_modifiers(true) if @pdc_key_modifiers
      end

      def apply_key_modifiers(event, raw)
        return event unless @pdc_key_modifiers

        if (raw.is_a?(String) || raw.is_a?(Integer)) && event.text&.match?(/\A[[:print:]]\z/)
          return apply_printable_modifiers(event)
        end
        return event unless raw.is_a?(Integer)

        character_chord = event.key.to_s.length == 1 && (event.ctrl? || event.meta?)
        special_key = event.key.to_s.match?(
          /\A(?:up|down|left|right|home|end|page_up|page_down|insert|delete|backspace|keypad_\w+|f\d+)\z/,
        )
        return event unless character_chord || special_key

        flags = ::Curses.get_key_modifiers
        KeyEvent.new(
          key: event.key,
          text: event.text,
          raw: event.raw || raw,
          ctrl: event.ctrl? || (flags & ::Curses::PDC_KEY_MODIFIER_CONTROL).positive?,
          meta: event.meta? || (flags & ::Curses::PDC_KEY_MODIFIER_ALT).positive?,
          shift: event.shift? || (flags & ::Curses::PDC_KEY_MODIFIER_SHIFT).positive?,
        )
      end

      def apply_printable_modifiers(event)
        flags = ::Curses.get_key_modifiers
        ctrl = (flags & ::Curses::PDC_KEY_MODIFIER_CONTROL).positive?
        alt = (flags & ::Curses::PDC_KEY_MODIFIER_ALT).positive?
        # Shift is already represented by the character (~ rather than `).
        return event unless ctrl || alt
        return event if ctrl && alt && WindowsKeyboard.altgr_character?(event.text)

        KeyEvent.new(key: event.key, raw: event.raw, ctrl: ctrl, meta: alt, shift: event.shift?)
      end

      def read_raw(timeout_ms: @poll_ms)
        return unless window

        pending = read_pending_raw
        return pending if pending

        window.timeout = timeout_ms if window.respond_to?(:timeout=)

        ch = window.getch
        return if ch == -1
        return unless ch

        log_keycode(ch)

        if MOUSE_SUPPORTED && ch.is_a?(Integer) && ch == ::Curses::KEY_MOUSE
          mouse = ::Curses.getmouse
          Fatty.debug("EventSource#read_raw: bstate=#{mouse&.bstate}", tag: :mouse)
          return decode_mouse(mouse)
        end

        return ch unless escape_char?(ch)

        read_escape_raw(ch)
      end

      def read_escape_raw(ch)
        nxt = with_window_timeout(escape_lookahead_ms) { window.getch }
        return ch if nxt == -1 || !nxt

        log_keycode(nxt)

        if csi_prefix?(nxt)
          suffix = read_escape_suffix
          seq = "[" + suffix
          if seq == BRACKETED_PASTE_START
            [:paste, read_bracketed_paste]
          elsif suffix.match?(/[\x40-\x7e]\z/)
            [ch, '[', suffix]
          else
            push_pending_raw(*suffix.chars.reverse)
            push_pending_raw(nxt)
            ch
          end
        elsif ss3_prefix?(nxt)
          suffix = with_window_timeout(escape_lookahead_ms) { window.getch }
          if suffix == -1 || !suffix
            [ch, nxt]
          else
            log_keycode(suffix)
            [ch, nxt, suffix]
          end
        else
          [ch, nxt]
        end
      end

      def ss3_prefix?(ch)
        ch == "O".ord || ch == "O"
      end

      def read_pending_raw
        @pending_raw ||= []
        @pending_raw.shift
      end

      def push_pending_raw(*values)
        @pending_raw ||= []
        values.each do |value|
          @pending_raw.unshift(value)
        end
      end

      def escape_lookahead_ms
        Fatty::Config.config.fetch(:esc_delay, ESCAPE_LOOKAHEAD_MS).to_i
      end

      def escape_char?(ch)
        ch.is_a?(Integer) && ch == 27
      end

      def csi_prefix?(ch)
        ch == "[".ord || ch == "["
      end

      def log_keycode(ch)
        Fatty.debug(
          :curses_getch,
          tag: :keycode,
          ch_class: ch.class.name,
          ch_inspect: ch.inspect,
          ch_int: (ch.is_a?(Integer) ? ch : nil),
          ch_chr: (ch.is_a?(Integer) && ch.between?(0, 255) ? ch.chr : nil),
        )
      end

      def with_window_timeout(ms)
        result = nil
        win = window
        if win&.respond_to?(:timeout=)
          begin
            win.timeout = ms
            result = yield
          ensure
            win.timeout = @poll_ms
          end
        else
          result = yield
        end
        result
      end

      def decode_mouse(mouse)
        return unless mouse&.respond_to?(:bstate)

        bstate = mouse.bstate

        ctrl  = (bstate & ::Curses::BUTTON_CTRL).positive?
        meta  = (bstate & ::Curses::BUTTON_ALT).positive?
        shift = (bstate & ::Curses::BUTTON_SHIFT).positive?

        button = mouse_button_from_bstate(bstate)
        return unless button

        Fatty::MouseEvent.new(
          button: button,
          x: mouse.x,
          y: mouse.y,
          ctrl: ctrl,
          meta: meta,
          shift: shift,
          raw: mouse,
        )
      end

      def mouse_button_from_bstate(bstate)
        button_state = bstate & ~MOUSE_MODIFIER_MASK
        return :scroll_up if (button_state & SCROLL_UP_BSTATE).positive?
        return :scroll_down if (button_state & SCROLL_DOWN_BSTATE).positive?

        MOUSE_BSTATE_BUTTON_MAP.each do |mask, button|
          return button if (button_state & mask).positive?
        end

        nil
      end

      def mouse_button_pressed?(button_state, const_name)
        ::Curses.const_defined?(const_name) && (button_state & ::Curses.const_get(const_name)).positive?
      end

      def read_escape_suffix
        suffix = +""
        done = false

        until done || suffix.length >= 64
          ch = with_window_timeout(escape_lookahead_ms) { window.getch }

          if ch == -1 || !ch
            done = true
          else
            log_keycode(ch)
            char = raw_char_to_s(ch)
            if char.bytesize != 1 || !char.ord.between?(0x20, 0x7e)
              push_pending_raw(ch)
              done = true
            else
              suffix << char
              done = char.ord.between?(0x40, 0x7e)
            end
          end
        end

        suffix
      end

      def read_bracketed_paste
        text = +""
        done = false
        limit = 1_000_000
        hit_limit = false

        until done
          ch = window.getch

          if ch == -1 || !ch
            done = true
          else
            text << raw_char_to_s(ch)
            if text.end_with?(BRACKETED_PASTE_END)
              text = text.delete_suffix(BRACKETED_PASTE_END)
              done = true
            end
          end

          if text.length >= limit
            hit_limit = true
            done = true
          end
        end

        Fatty.debug("EventSource#read_bracketed_paste: hit limit #{limit}", tag: :keycode) if hit_limit
        text
      end

      def raw_char_to_s(ch)
        case ch
        when String
          ch
        when Integer
          ch.between?(0, 255) ? ch.chr : ""
        else
          ""
        end
      end
    end
  end
end
