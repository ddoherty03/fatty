# frozen_string_literal: true

require_relative "pdcurses_keys"

module Fatty
  module Curses
    # The KeyDecoder class is responsible for converting raw key events returned
    # by the curses library into KeyEvent's to be used by Fatty. This allows
    # Fatty to deal with keyboard actions using friendly names, like
    # :home. :page_down, :f5, and so forth.  It also sets the modifiers, :shift,
    # :ctrl, and :meta, in the KeyEvent so that the KeyMap can assign different
    # actions to the modified keys.
    class KeyDecoder
      CSI_CURSOR_KEYS = {
        'A' => :up,
        'B' => :down,
        'C' => :right,
        'D' => :left,
        'H' => :home,
        'F' => :end
      }.freeze
      CSI_TILDE_KEYS = {
        '1' => :home,
        '2' => :insert,
        '3' => :delete,
        '4' => :end,
        '5' => :page_up,
        '6' => :page_down,
        '7' => :home,
        '8' => :end
      }.freeze
      SS3_TO_EVENT = {
        "j" => KeyEvent.new(key: :keypad_multiply),
        "k" => KeyEvent.new(key: :keypad_plus),
        "l" => KeyEvent.new(key: :keypad_comma),
        "m" => KeyEvent.new(key: :keypad_minus),
        "n" => KeyEvent.new(key: :keypad_decimal),
        "o" => KeyEvent.new(key: :keypad_divide),
        "p" => KeyEvent.new(key: :keypad_0),
        "q" => KeyEvent.new(key: :keypad_1),
        "r" => KeyEvent.new(key: :keypad_2),
        "s" => KeyEvent.new(key: :keypad_3),
        "t" => KeyEvent.new(key: :keypad_4),
        "u" => KeyEvent.new(key: :keypad_5),
        "v" => KeyEvent.new(key: :keypad_6),
        "w" => KeyEvent.new(key: :keypad_7),
        "x" => KeyEvent.new(key: :keypad_8),
        "y" => KeyEvent.new(key: :keypad_9),
        "M" => KeyEvent.new(key: :keypad_enter),
      }.freeze

      attr_reader :map, :env

      def initialize(env: Env.detect)
        @env = env
        @map = {}
        @sequence_map = {}
        load_builtin_map
        load_pdcurses_map
        load_user_config
      end

      # Return a KeyEvent object based on the raw keyboard input as returned by
      # Screen#read_raw.
      def decode(raw)
        return unless raw

        result =
          case raw
          when Array
            if raw.length == 3 && raw[0] == 27 && raw[1] == '['
              decode_csi(raw)
            elsif raw.length == 3 && ss3_sequence?(raw)
              decode_ss3(raw)
            else
              decode_meta(raw)
            end
          else
            decode_single(raw)
          end
        Fatty.debug(
          :key_decode,
          tag: :keycode,
          terminal: env[:terminal],
          raw: raw.inspect,
          key: result&.key,
          text: result&.text.inspect,
          ctrl: result&.ctrl?,
          meta: result&.meta?,
          shift: result&.shift?,
        )
        result
      end

      private

      # simplecov:disable

      def decode_csi(raw)
        if (spec = @sequence_map["\e[#{raw.last}"])
          Fatty.debug(:keydef_sequence, tag: :keycode, raw: raw.inspect, mapping: spec)
          return KeyEvent.new(**spec, raw: raw)
        end

        if (match = raw.last.match(/\A(?:1(?:;(\d+))?)?([ABCDHF])\z/))
          key = CSI_CURSOR_KEYS.fetch(match[2])
          modifier = match[1]
        elsif (match = raw.last.match(/\A([1-8])(?:;(\d+))?~\z/))
          key = CSI_TILDE_KEYS.fetch(match[1])
          modifier = match[2]
        end
        modifier = (modifier || '1').to_i
        if key && modifier.between?(1, 16)
          bits = modifier - 1
          KeyEvent.new(
            key: key,
            raw: raw,
            shift: (bits & 1).positive?,
            meta: (bits & 10).positive?,
            ctrl: (bits & 4).positive?,
          )
        else
          # Preserve one nonprinting unknown event for the normal key alert.
          KeyEvent.new(key: "\e[#{raw.last}".inspect, raw: raw)
        end
      end

      def ss3_sequence?(raw)
        raw[0] == 27 && raw[1] == "O"
      end

      def decode_ss3(raw)
        _esc, _prefix, suffix = raw
        event = SS3_TO_EVENT[raw_char_to_s(suffix)]
        if event
          KeyEvent.new(
            key: event.key,
            ctrl: event.ctrl?,
            meta: event.meta?,
            shift: event.shift?,
            raw: raw,
          )
        else
          KeyEvent.new(key: raw_char_to_s(suffix).to_sym, raw: raw)
        end
      end

      def raw_char_to_s(value)
        value.is_a?(Integer) ? value.chr : value.to_s
      end

      # Handle the decoding of meta keys which are returned as an Array of the
      # escape code followed by another key, nxt, which can be either a String
      # or an Integer.
      def decode_meta((esc, nxt))
        case nxt
        when String
          # Meta + printable => action key, not self-insert
          KeyEvent.new(
            key:  nxt.to_sym,
            meta: true,
            raw:  [esc, nxt],
          )
        when Integer
          # Meta + NUL => Meta-Ctrl-@
          if nxt == 0
            return KeyEvent.new(
              key:  :'@',
              ctrl: true,
              meta: true,
              raw:  [esc, nxt],
            )
          end

          if (base = @map[nxt])
            KeyEvent.new(
              key:   base.key,
              ctrl:  base.ctrl?,
              shift: base.shift?,
              meta:  true,
              raw:   [esc, nxt],
            )
          else
            KeyEvent.new(key: nxt, meta: true, raw: [esc, nxt])
          end
        end
      end

      # Decode a raw input returned as a single character rather than an Array.
      def decode_single(ch)
        ch = 8 if ch == "\b" # Some curses builds return BS as a string.

        if ch.is_a?(Integer) && @map.key?(ch)
          Fatty.debug("#{self.class}#decode_single: #{ch} found in @map -> #{@map[ch]}", tag: :keycode)
          ev = @map[ch]

          # Some terminals/configs map printable ASCII keycodes (like 97 for "a")
          # through keydefs. Those KeyEvents often have nil text, which breaks
          # self-insert in sessions that fall back on ev.text.
          if ev.respond_to?(:text) && ev.text.nil? &&
             ev.respond_to?(:ctrl?) && ev.respond_to?(:meta?) &&
             !ev.ctrl? && !ev.meta? &&
             ch.between?(32, 126)

            KeyEvent.new(
              key:   ev.key,
              text:  ch.chr,
              ctrl:  ev.ctrl?,
              meta:  ev.meta?,
              shift: ev.shift?,
              raw:   ch,
            )
          else
            ev
          end
        else
          Fatty.debug(:key_decode_fallback, tag: :keycode, raw: ch.inspect)
          fallback_decode(ch)
        end
      end

      def fallback_decode(ch, raw: nil)
        case ch
        when Integer
          # Many Ruby curses builds return Integers for printable characters
          # (e.g. 97 for "a"). Treat printable ASCII as self-inserting text.
          if (32..126).cover?(ch)
            fallback_decode(ch.chr, raw: ch)
          elsif ch == 10 || ch == 13
            # Enter can arrive as LF (10) or CR (13). Do this BEFORE ctrl-letter mapping.
            KeyEvent.new(key: :enter, text: "\n", raw: ch)
          elsif ch == 0
            # Ctrl-@ => NUL
            KeyEvent.new(key: :'@', ctrl: true, raw: ch)
          elsif (1..26).cover?(ch)
            KeyEvent.new(key: (ch + 96).chr.to_sym, ctrl: true, raw: ch)
          elsif ch == 27
            KeyEvent.new(key: :escape, raw: ch)
          else
            KeyEvent.new(key: ch, raw: ch)
          end
        when String
          key =
            case ch
            when " "  then :space
            when "\t" then :tab
            when "\n", "\r" then :enter
            else
              # bindable “literal” key, e.g. "h" => :h, "x" => :x, "." => :"."
              ch.to_sym
            end
          KeyEvent.new(key: key, text: ch, raw: ch)
        end
      end

      # Add to the @map any keydefs defined by the user for the terminal
      # detected in the environment.  The user config, usually in
      # ~/.config/fatty/keydefs.yml, takes into account the vagaries of how
      # different terminal programs process keys.
      def load_user_config
        config = Fatty::Config.keydefs
        return unless config

        terminal = @env[:terminal]
        Fatty.info("KeyDecoder#load_user_config: detected terminal `#{terminal}`")
        Fatty.info("KeyDecoder#load_user_config: only keydefs for `#{terminal}` will be loaded")
        section = keydef_section(config, terminal.to_s)
        return unless section

        section.each do |code, spec|
          if code.to_s == "sequences"
            register_user_sequences(spec)
          else
            register_user_keydef(code, spec)
          end
        end
      end

      # Labels survive config-key normalization; the sequence stays a value.
      def register_user_sequences(definitions)
        unless definitions.is_a?(Hash)
          Fatty.warn("keydefs sequences must be a mapping of labels to definitions", tag: :keycode)
          return
        end

        paste_delimiters = ["\e[200~", "\e[201~"]
        modifiers = [:ctrl, :meta, :shift]
        allowed_keys = [:key, *modifiers]
        definitions.each do |label, value|
          spec = normalize_spec(value)
          sequence = spec.delete(:sequence)
          unless sequence.is_a?(String) && sequence.match?(%r{\A\e\[[0-?]*[ -/]*[@-~]\z}) &&
                 sequence.bytesize <= 66 && !paste_delimiters.include?(sequence)
            raise ArgumentError, "sequence must be a complete CSI key sequence (not a paste delimiter)"
          end
          unless spec[:key].is_a?(Symbol) && (spec.keys - allowed_keys).empty? &&
                 modifiers.all? { |flag| !spec.key?(flag) || spec[flag] == true || spec[flag] == false }
            raise ArgumentError, "supply a key name and optional boolean ctrl/meta/shift modifiers"
          end

          @sequence_map[sequence] = spec
        rescue ArgumentError => e
          Fatty.warn("Ignoring keydefs sequence #{label.inspect}: #{e.message}", tag: :keycode)
        end
      end

      def register_user_keydef(code, spec)
        @map[Integer(code.to_s)] = KeyEvent.new(**normalize_spec(spec))
        Fatty.debug("KeyDecoder#load_user_config: user keydef: code: #{code} -> #{spec}", tag: :keycode)
      end

      # Because =fat_config= canonicalizes keys by translating hyphen (-) to
      # underscore (_) so that the keys are valid ruby varaible names, we need
      # to look for that variation of the terminal name to get the right
      # section of the keydefs.yml config Hash.
      def keydef_section(config, terminal)
        config[terminal.to_sym] ||
          config[terminal] ||
          config[terminal.tr("-", "_").to_sym] ||
          config[terminal.tr("-", "_")]
      end

      # Add to the @map keydefs as assumed by the curses library, defined in the
      # constant Fatty::CUSRSES_TO_EVENT.  These can be overridden by the the
      # user config in #load_user_config.
      def load_builtin_map
        Fatty.info("#{self.class}#load_builtin_map from CURSES_TO_EVENT", tag: :keycode)
        CURSES_TO_EVENT.each do |code, event|
          @map[code] = event
          Fatty.debug("KeyDecoder#load_builtin_map: system keydef: code: #{code} -> event: #{event}", tag: :keycode)
        end
      end

      # Derive the wide/narrow key offset from a public curses constant.
      def load_pdcurses_map
        return unless ::Curses::VERSION.start_with?("PDCurses")

        @map.merge!(PDCursesKeys.events(::Curses::KEY_BACKSPACE - 0x07))
      end

      # Make sure the user config Hash uses symbols for its keys.  Return the
      # Hash as so corrected.
      def normalize_spec(value)
        unless value.is_a?(Hash)
          raise ArgumentError, "keydef spec must be a Hash, got #{value.class}: #{value.inspect}"
        end

        spec = value.transform_keys(&:to_sym)
        spec[:key] = spec[:key].to_sym if spec[:key].is_a?(String)
        spec
      end
    end
  end
end
