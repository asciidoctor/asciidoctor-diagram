require_relative 'test_helper_methods'

describe 'Tool path attributes', :broken_on_windows do
  # A stand-in for dot that records that it ran and then runs the real dot, so the diagram is still generated.
  def create_recording_dot
    real_dot = ::Asciidoctor::Diagram::Which.which('dot')
    script = File.expand_path('recording-dot')
    File.write(script, "#!/bin/sh\ntouch '#{File.expand_path('recording-dot-ran')}'\nexec '#{real_dot}' \"$@\"\n")
    File.chmod(0755, script)
    script
  end

  def recording_dot_ran?
    File.exist?('recording-dot-ran')
  end

  # Converts the document and returns the warnings that were logged.
  def render(doc, options)
    memory_logger = ::Asciidoctor::MemoryLogger.new
    previous_logger = ::Asciidoctor::LoggerManager.logger
    ::Asciidoctor::LoggerManager.logger = memory_logger
    begin
      ::Asciidoctor.load(StringIO.new(doc), {:attributes => {'diagram-on-error' => 'abort'}}.merge(options))
    ensure
      ::Asciidoctor::LoggerManager.logger = previous_logger
    end
    memory_logger.messages.select { |m| m[:severity] == :WARN }.map { |m| m[:message] }
  end

  def diagram_block(doc)
    <<-eos
#{doc}

[graphviz, format=svg]
----
digraph { a -> b }
----
    eos
  end

  it 'should use a tool path from the document header in SAFE mode without a warning' do
    dot = create_recording_dot

    warnings = render diagram_block(":graphvizdot: #{dot}"), :safe => :safe

    expect(recording_dot_ran?).to be true
    expect(warnings).to be_empty
  end

  it 'should use a tool path from the document header in SERVER mode with a deprecation warning' do
    dot = create_recording_dot

    warnings = render diagram_block(":graphvizdot: #{dot}"), :safe => :server

    expect(recording_dot_ran?).to be true
    expect(warnings).to include(a_string_including("'graphvizdot'", 'asciidoctor-diagram 4.0 will ignore it'))
  end

  it 'should use a tool path from block attributes in SERVER mode with a deprecation warning' do
    dot = create_recording_dot

    warnings = render <<-eos, :safe => :server
[graphviz, format=svg, graphvizdot="#{dot}"]
----
digraph { a -> b }
----
    eos

    expect(recording_dot_ran?).to be true
    expect(warnings).to include(a_string_including("'graphvizdot'", 'asciidoctor-diagram 4.0 will ignore it'))
  end

  it 'should use a tool path from the document header in a nested document in SERVER mode with a deprecation warning' do
    dot = create_recording_dot

    warnings = render <<-eos, :safe => :server
:graphvizdot: #{dot}

|===
a|
[graphviz, format=svg]
----
digraph { a -> b }
----
|===
    eos

    expect(recording_dot_ran?).to be true
    expect(warnings).to include(a_string_including("'graphvizdot'", 'asciidoctor-diagram 4.0 will ignore it'))
  end

  it 'should use a tool path set through the API in SERVER mode without a warning' do
    dot = create_recording_dot

    warnings = render diagram_block(''), :safe => :server, :attributes => {'diagram-on-error' => 'abort', 'graphvizdot' => dot}

    expect(recording_dot_ran?).to be true
    expect(warnings).to be_empty
  end
end
