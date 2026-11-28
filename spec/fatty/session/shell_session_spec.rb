# frozen_string_literal: true

require "tmpdir"
require "fileutils"

module Fatty
  RSpec.describe ShellSession do
    def init_shell_session(session, modal_active: false, rows: 5, cols: 80, theme_version: 0)
      output_rect = { row: 0, rows: rows, cols: cols }
      screen = instance_double(Fatty::Screen, output_rect: output_rect)
      renderer = instance_double(
        Fatty::Renderer,
        screen: screen,
        theme_version: theme_version,
      )
      terminal = instance_double(
        Fatty::Terminal,
        screen: screen,
        renderer: renderer,
        modal_active?: modal_active,
        env: { terminal: "windows-terminal" },
      )
      allow(terminal).to receive(:apply_command)
      allow(terminal).to receive(:render_frame)
      session.init(terminal: terminal)
      session
    end

    describe "#init" do
      it "initializes and registers its output session" do
        session = Fatty::ShellSession.new
        terminal = instance_double(Fatty::Terminal)

        expect(session.output_session).to receive(:init).with(terminal: terminal).and_call_original

        commands = session.init(terminal: terminal)
        expect(commands.map(&:action)).to eq([:register_session, :resize])
        expect(commands.first.payload[:session]).to be(session.output_session)
        expect(commands.last.target).to eq(session.output_session.id)
      end
    end

    describe "#update" do
      it "handles :terminal_paste by inserting normalized text into the field" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(session, :terminal_paste, text: "hello\nworld\n")

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("hello world ")
      end

      it "handles :popup_result for history search" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(
          session,
          :popup_result,
          kind: :history_search,
          item: "bundle exec rspec",
        )

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("bundle exec rspec")
      end

      it "handles :popup_result for completion" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("st")

        commands = update(
          session,
          :popup_result,
          kind: :completion,
          item: "git status",
        )

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("git status ")
      end

      it "routes keys to the output session when the pager is active" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        allow(session.output_session)
          .to receive(:pager_active?)
                .and_return(true)

        ev = key(:pagedown)

        commands = update(session, :key, event: ev)

        expect(commands.length).to eq(1)
        expect(commands.first.target).to eq(session.output_session.id)
        expect(commands.first.action).to eq(:key)
        expect(commands.first.payload[:event]).to be(ev)
      end

      it "saves accepted history search filter text to popup filter history" do
        session = Fatty::ShellSession.new(history_path: nil)

        commands = apply_action(session, :history_search)
        popup = commands.first.payload.fetch(:session)

        popup.field.buffer.replace("tty")
        apply_action(popup, :popup_accept)

        expect(session.history.previous_for(
          :popup_filter,
          current: "",
          ctx: {
            kind: :popup_filter,
            popup: :history_search,
            prompt: "Narrow: ",
          },
        )).to eq("tty")
      end

      it "handles enter by submitting the current line" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("clear")

        commands = update(session, :key, event: key(:enter))

        expect(commands.map(&:target)).to eq([session.output_session.id, :alert])
        expect(commands.map(&:action)).to eq([:clear, :clear])
      end

      it "handles return by submitting the current line" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("quit")

        commands = update(session, :key, event: key(:return))

        expect(commands.length).to eq(1)
        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:quit)
      end

      it "descends into a selected directory in a path completion popup" do
        Dir.mktmpdir("fatty_popup_path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "usr", "bin"))
          FileUtils.mkdir_p(File.join(dir, "usr", "lib"))
          File.write(File.join(dir, "usr", "bin", "ruby"), "x")

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("#{dir}/usr/")
          commands = apply_action(session, :completion_popup)
          popup = commands.first.payload.fetch(:session)

          item = popup.displayed.find { |candidate| candidate.end_with?(native_completion_path("/bin/")) }

          result = update(
            session,
            :popup_tab,
            kind: :completion,
            item: item,
            query: popup.field.buffer.text,
            session: popup,
          )

          expect(result).to eq([])
          expect(popup.field.buffer.text).to eq("")
          expect(popup.displayed).to include(native_completion_path("#{dir}/usr/bin/ruby"))
          expect(popup.title).to include(native_completion_path("#{dir}/usr/bin/"))
        end
      end

      it "ascends to the parent directory in a path completion popup" do
        Dir.mktmpdir("fatty_popup_path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "usr", "bin"))
          FileUtils.mkdir_p(File.join(dir, "usr", "lib"))
          File.write(File.join(dir, "usr", "bin", "ruby"), "x")
          File.write(File.join(dir, "usr", "bin", "rake"), "x")
          File.write(File.join(dir, "usr", "lib", "libfoo.so"), "x")

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("#{dir}/usr/bin/")
          commands = apply_action(session, :completion_popup)
          popup = commands.first.payload.fetch(:session)

          result = update(
            session,
            :popup_backtab,
            kind: :completion,
            item: "#{dir}/usr/bin/",
            query: "",
            session: popup,
          )

          expect(result).to eq([])
          expect(popup.field.buffer.text).to eq("")
          expect(popup.displayed).to include(native_completion_path("#{dir}/usr/lib/"))
          expect(popup.title).to include(native_completion_path("#{dir}/usr/"))
        end
      end

      it "accepts a path from a navigated completion popup without appending a space" do
        Dir.mktmpdir("fatty_popup_path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "usr", "bin"))
          FileUtils.mkdir_p(File.join(dir, "usr", "lib"))
          File.write(File.join(dir, "usr", "bin", "ruby"), "x")
          File.write(File.join(dir, "usr", "bin", "rake"), "x")

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("#{dir}/usr/")
          commands = apply_action(session, :completion_popup)
          popup = commands.first.payload.fetch(:session)

          update(
            session,
            :popup_tab,
            kind: :completion,
            item: popup.displayed.find { |candidate| candidate.end_with?(native_completion_path("/bin/")) },
            query: "",
            session: popup,
          )

          result = update(
            session,
            :popup_result,
            kind: :completion,
            item: popup.displayed.find { |candidate| candidate.end_with?(native_completion_path("/ruby")) },
          )

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq(native_completion_path("#{dir}/usr/bin/ruby"))
        end
      end

      it "alerts for an unbound key" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(session, :key, event: key(:f99))

        expect(commands.length).to eq(1)
        expect(commands.first.target).to eq(:alert)
        expect(commands.first.action).to eq(:show)
        expect(commands.first.payload[:alert].role).to eq(:warn)
      end

      it "ignores non-KeyEvent key payloads" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(session, :key, event: Object.new)

        expect(commands).to eq([])
      end

      it "alerts for an undefined key" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(
          session,
          :key,
          event: Fatty::KeyEvent.new(key: 544, raw: 544),
        )

        alert = commands.first.payload[:alert]

        expect(alert.role).to eq(:error)
        expect(alert.text).to include("Undefined key: 544")
        expect(alert.text).to include("terminal: windows-terminal")
        expect(alert.text).to include("keydefs.yml")
      end

      it "alerts for an unbound named key" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(session, :key, event: key(:f99))

        alert = commands.first.payload[:alert]

        expect(alert.role).to eq(:warn)
        expect(alert.text).to include("Unbound key: f99")
        expect(alert.text).to include("keybindings.yml")
      end

      it "ignores unknown commands" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = update(session, :bogus)

        expect(commands).to eq([])
      end

      it "forwards resize to its output session" do
        session = Fatty::ShellSession.new
        init_shell_session(session)
        commands = session.update(Fatty::Command.session(session.id, :resize))

        expect(commands.size).to eq(1)

        command = commands.first
        expect(command.target).to eq(session.output_session.id)
        expect(command.action).to eq(:resize)
        expect(command.payload).to eq({})
      end
    end

    describe "#view" do
      it "renders output and input when input is not suppressed" do
        session = Fatty::ShellSession.new
        init_shell_session(session, modal_active: false)

        expect(session.output_session).to receive(:view)
        expect(session.renderer)
          .to receive(:render_input_field)
                .with(session.field)

        session.view
      end

      it "renders output and clears input when a modal is active" do
        session = Fatty::ShellSession.new
        init_shell_session(session, modal_active: true)

        expect(session.output_session).to receive(:view)
        expect(session.renderer).to receive(:clear_input_field)
        expect(session.renderer).not_to receive(:render_input_field)

        session.view
      end
    end

    describe "#tick" do
      it "delegates to output_session" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        expect(session.output_session).to receive(:tick).and_return(true)
        expect(session.tick).to be(true)
      end
    end

    describe "#pager_active?" do
      it "delegates to output_session" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        allow(session.output_session).to receive(:pager_active?).and_return(true)
        expect(session.pager_active?).to be(true)
      end
    end

    describe "#persist!" do
      it "persists history" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        allow(session.history).to receive(:save!)

        session.persist!

        expect(session.history).to have_received(:save!)
      end
    end

    describe "actions" do
      it "submits an empty line without commands" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        expect(apply_action(session, :submit_line)).to eq([])
      end

      it "submits quit as a terminal quit command" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("quit")

        commands = apply_action(session, :submit_line)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:quit)
      end

      it "submits clear as output and alert clear commands" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("clear")

        commands = apply_action(session, :submit_line)

        expect(commands.map(&:target)).to eq([session.output_session.id, :alert])
        expect(commands.map(&:action)).to eq([:clear, :clear])
      end

      it "submits a line through the accept callback" do
        callback = lambda do |_line, env|
          env.append("callback output\n")
          "result output\n"
        end

        session = Fatty::ShellSession.new(on_accept: callback)
        init_shell_session(session)

        session.field.buffer.replace("hello")

        commands = apply_action(session, :submit_line)
        expect(session.terminal)
          .to have_received(:apply_command)
                .with(have_attributes(action: :begin_command))
        expect(commands.map(&:action))
          .to eq([:append, :append, :finish_command])
        expect(commands[0].payload[:text]).to eq("callback output\n")
        expect(commands[1].payload[:text]).to eq("result output\n")
      end

      it "submits default command output" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        expect(session.terminal).to receive(:suspend).and_yield
        session.field.buffer.replace("echo hello")
        commands = apply_action(session, :submit_line)
        expect(session.terminal)
          .to have_received(:apply_command)
                .with(have_attributes(action: :begin_command))
        expect(commands.map(&:action))
          .to eq([:append, :append, :finish_command])
        expect(commands[0].payload[:text]).to eq("$ echo hello\n")
      end

      it "submits command arrays returned by the accept callback" do
        callback = lambda do |_line, env|
          [
            env.append("one\n"),
            env.append("two\n"),
          ]
        end
        session = Fatty::ShellSession.new(on_accept: callback)
        init_shell_session(session)

        session.field.buffer.replace("hello")
        commands = apply_action(session, :submit_line)
        expect(session.terminal)
          .to have_received(:apply_command)
                .with(have_attributes(action: :begin_command))
        expect(commands.map(&:action))
          .to eq([:append, :append, :finish_command])
        expect(commands[0].payload[:text]).to eq("one\n")
        expect(commands[1].payload[:text]).to eq("two\n")
      end

      it "submits and switches output to scrolling mode" do
        callback = lambda do |_line, env|
          env.append("callback output\n")
        end

        session = Fatty::ShellSession.new(on_accept: callback)
        init_shell_session(session)

        session.field.buffer.replace("hello")
        commands = apply_action(session, :submit_and_scroll)
        expect(session.terminal)
          .to have_received(:apply_command)
                .with(have_attributes(action: :begin_command))
        expect(commands.map(&:action))
          .to eq([:append, :finish_command, :paging_to_scrolling])
        expect(commands[0].payload[:text]).to eq("callback output\n")
        expect(commands[0].target).to eq(session.output_session.id)
      end

      it "interrupts paging" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        allow(session.output_session).to receive(:pager_active?).and_return(true)

        commands = apply_action(session, :interrupt)

        expect(commands.first.target).to eq(session.output_session.id)
        expect(commands.first.action).to eq(:quit_paging)
      end

      it "interrupts by quitting when paging is inactive" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :interrupt)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:quit)
      end

      it "interrupt_if_empty quits when input is empty" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :interrupt_if_empty)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:quit)
      end

      it "interrupt_if_empty deletes forward when input is not empty" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        session.field.buffer.replace("abc")
        session.field.buffer.cursor = 1

        commands = apply_action(session, :interrupt_if_empty)

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("ac")
      end

      it "interrupt_if_empty quits paging when pager is active" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        allow(session.output_session).to receive(:pager_active?).and_return(true)

        commands = apply_action(session, :interrupt_if_empty)

        expect(commands.first.target).to eq(session.output_session.id)
        expect(commands.first.action).to eq(:quit_paging)
      end

      it "clears output" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :clear_output)

        expect(commands.first.target).to eq(session.output_session.id)
        expect(commands.first.action).to eq(:clear)
      end

      it "cycles theme" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :cycle_theme)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:cycle_theme)
      end

      it "chooses theme" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :choose_theme)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:choose_theme)
      end

      it "records prefix digits" do
        session = Fatty::ShellSession.new
        init_shell_session(session)

        commands = apply_action(session, :count_digit, 4)

        expect(commands).to eq([])
        expect(session.counter.digits).to eq("4")
      end

      it "cycles completion without changing real buffer text" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[status stash] },
        )
        init_shell_session(session)

        session.field.buffer.replace("git st")

        commands = apply_action(session, :complete)

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("git sta")
        expect(session.field.autosuggestion).to eq("git status")
      end

      it "cycles previous completion" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[status stash] },
        )
        init_shell_session(session)

        session.field.buffer.replace("git st")

        apply_action(session, :complete)
        apply_action(session, :complete)

        commands = apply_action(session, :complete_previous)

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("git sta")
        expect(session.field.autosuggestion).to eq("git stash")
      end

      it "shows the next completion as a virtual suffix when there are multiple candidates" do
        Dir.mktmpdir("fatty_shell_history") do |dir|
          history_path = File.join(dir, "history.jsonl")
          session = Fatty::ShellSession.new(
            completion_proc: ->(_buffer) { ["fold", "form"] },
            history_path: history_path,
          )

          session.field.buffer.replace("fo")

          result = apply_action(session, :complete)

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq("fo")
          expect(session.field.state[3]).to eq("ld")
        end
      end

      it "commits a sole completion candidate before session initialization" do
        Dir.mktmpdir("fatty_shell_history") do |dir|
          history_path = File.join(dir, "history.jsonl")
          session = Fatty::ShellSession.new(
            completion_proc: ->(_buffer) { ["fold"] },
            history_path: history_path,
          )

          session.field.buffer.replace("fo")

          result = apply_action(session, :complete)

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq("fold")
          expect(session.field.state[3]).to eq("")
        end
      end

      it "cycles backward from the current completion" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[status stash stage] },
        )
        init_shell_session(session)

        session.field.buffer.replace("git st")

        apply_action(session, :complete)
        expect(session.field.buffer.text).to eq("git sta")
        expect(session.field.autosuggestion).to eq("git status")

        apply_action(session, :complete)
        expect(session.field.autosuggestion).to eq("git status")

        apply_action(session, :complete)
        expect(session.field.autosuggestion).to eq("git stash")

        commands = apply_action(session, :complete_previous)

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("git sta")
        expect(session.field.state[3]).to eq("tus")
        expect(session.field.autosuggestion).to eq("git status")
      end

      it "opens and filters Windows path completions through the F2 binding" do
        allow(Gem).to receive(:win_platform?).and_return(true)
        Dir.mktmpdir("fatty_windows_popup") do |dir|
          FileUtils.mkdir_p(File.join(dir, "Downloads", "one"))
          FileUtils.mkdir_p(File.join(dir, "Downloads", "two"))
          allow(Dir).to receive(:home).and_return(dir)
          session = Fatty::ShellSession.new
          init_shell_session(session)
          session.field.buffer.replace('dir ~\\Downloads\\')
          event = Fatty::KeyEvent.new(key: :f2)
          action = Fatty::Keymaps.emacs.resolve(event, contexts: [:input, :text, :terminal])
          commands = apply_action(session, action)
          popup = commands.first.payload.fetch(:session)
          expect(popup.displayed).to include('~\\Downloads\\one\\', '~\\Downloads\\two\\')
          update(session, :popup_result, kind: :completion, item: '~\\Downloads\\one\\')
          expect(session.field.buffer.text).to eq('dir ~\\Downloads\\one\\')
        end
      end

      it "opens completion popup for multiple candidates" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[clear cd] },
        )
        init_shell_session(session)

        session.field.buffer.replace("c")

        commands = apply_action(session, :completion_popup)

        popup = commands.first.payload.fetch(:session)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:push_modal)
        expect(popup).to be_a(Fatty::PopUpSession)
      end

      it "does not append a space when accepting a path completion from the popup" do
        Dir.mktmpdir("fatty_popup_path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "Downloads", "tmp"))
          FileUtils.mkdir_p(File.join(dir, "Downloads", "work"))
          allow(Dir).to receive(:home).and_return(dir)

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("ls -l ~/Downloads/")
          commands = apply_action(session, :completion_popup)
          popup = commands.first.payload.fetch(:session)

          item = popup.displayed.find { |candidate| candidate.end_with?(native_completion_path("tmp/")) }

          result = update(
            session,
            :popup_result,
            kind: :completion,
            item: item,
          )

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq(native_completion_path("ls -l ~/Downloads/tmp/"))
        end
      end

      it "does not append a space for a single path completion candidate" do
        Dir.mktmpdir("fatty_popup_path") do |dir|
          FileUtils.mkdir_p(File.join(dir, "Downloads"))
          allow(Dir).to receive(:home).and_return(dir)

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("ls -l ~/Down")

          result = apply_action(session, :completion_popup)

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq(native_completion_path("ls -l ~/Downloads/"))
        end
      end

      it "applies completion directly for a single candidate" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[clear] },
        )
        init_shell_session(session)

        session.field.buffer.replace("cl")

        commands = apply_action(session, :completion_popup)

        expect(commands).to eq([])
        expect(session.field.buffer.text).to eq("clear ")
      end

      it "commits a sole completion candidate after session initialization" do
        Dir.mktmpdir("fatty_shell_history") do |dir|
          history_path = File.join(dir, "history.jsonl")
          session = Fatty::ShellSession.new(
            completion_proc: ->(_buffer) { ["fold"] },
            history_path: history_path,
          )
          init_shell_session(session)

          session.field.buffer.replace("fo")

          result = apply_action(session, :complete)

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq("fold")
          expect(session.field.state[3]).to eq("")
        end
      end

      it "commits a sole directory path completion with a trailing slash" do
        Dir.mktmpdir("fatty_path_completion") do |dir|
          FileUtils.mkdir_p(File.join(dir, "Downloads", "tmp"))
          allow(Dir).to receive(:home).and_return(dir)

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("~/Down")

          result = apply_action(session, :complete)

          expect(result).to eq([])
          expect(session.field.buffer.text).to eq(native_completion_path("~/Downloads/"))
          expect(session.field.state[3]).to eq("")
        end
      end

      it "does nothing for completion popup with no candidates" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { [] },
        )
        init_shell_session(session)

        session.field.buffer.replace("xyz")

        expect(apply_action(session, :completion_popup)).to eq([])
      end

      it "opens a popup instead of applying a single directory completion for a path without a trailing slash" do
        Dir.mktmpdir("fatty_popup") do |dir|
          FileUtils.mkdir_p(File.join(dir, "src"))
          File.write(File.join(dir, "src", "alpha.rb"), "x")
          File.write(File.join(dir, "src", "beta.rb"), "x")

          allow(Dir).to receive(:home).and_return(dir)

          session = Fatty::ShellSession.new
          init_shell_session(session)

          session.field.buffer.replace("ls -l ~/src")

          commands = apply_action(session, :completion_popup)

          popup = commands.first.payload.fetch(:session)

          expect(session.field.buffer.text).to eq("ls -l ~/src")
          expect(commands.first.target).to eq(:terminal)
          expect(commands.first.action).to eq(:push_modal)
          expect(popup).to be_a(Fatty::PopUpSession)
        end
      end

      it "seeds completion popup from the prefix before point" do
        session = Fatty::ShellSession.new(
          completion_proc: ->(_buffer) { %w[cd clear echo exit help history ls pwd theme] },
        )
        init_shell_session(session)

        session.field.buffer.text.replace("e four score and seven")
        session.field.buffer.cursor = 1

        commands = apply_action(session, :completion_popup)

        popup = commands.first.payload.fetch(:session)

        expect(commands.first.target).to eq(:terminal)
        expect(commands.first.action).to eq(:push_modal)
        expect(popup).to be_a(Fatty::PopUpSession)
        expect(popup.instance_variable_get(:@field).buffer.text).to eq("e")
      end

      it "opens command history search" do
        Dir.mktmpdir do |dir|
          history_path = File.join(dir, "history.jsonl")
          session = Fatty::ShellSession.new(history_path: history_path)
          init_shell_session(session)

          session.history.add("ls", kind: :command)
          session.history.add("needle", kind: :search_string)
          session.history.add("pwd", kind: :command)

          commands = apply_action(session, :history_search)

          popup = commands.first.payload.fetch(:session)

          expect(commands.first.target).to eq(:terminal)
          expect(commands.first.action).to eq(:push_modal)
          expect(popup).to be_a(Fatty::PopUpSession)
          expect(popup.send(:call_source, nil)).to eq(%w[ls pwd])
        end
      end

      it "restores shell input immediately when the accept callback is interrupted" do
        callback = lambda do |_line, env|
          env.append("partial output\n")
          raise Fatty::Interrupt
        end

        session = Fatty::ShellSession.new(on_accept: callback)
        init_shell_session(session)
        session.field.buffer.replace("checkup")

        commands = apply_action(session, :submit_line)
        expect(commands).to eq([])

        applied = []
        expect(session.terminal)
          .to have_received(:apply_command)
                .at_least(:once) do |command|
          applied << command
        end
        expect(applied.map(&:action))
          .to include(
            :begin_command,
            :append,
            :finish_command,
            :quit_paging,
          )
        expect(session.terminal).to have_received(:render_frame).once
      end
    end
  end
end
