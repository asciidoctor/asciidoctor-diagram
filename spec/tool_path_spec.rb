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

  def render(doc, options)
    ::Asciidoctor.load(StringIO.new(doc), {:attributes => {'diagram-on-error' => 'abort'}}.merge(options))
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

  it 'should use a tool path from the document header in SAFE mode' do
    dot = create_recording_dot

    render diagram_block(":graphvizdot: #{dot}"), :safe => :safe

    expect(recording_dot_ran?).to be true
  end

  it 'should ignore a tool path from the document header in SERVER mode' do
    dot = create_recording_dot

    render diagram_block(":graphvizdot: #{dot}"), :safe => :server

    expect(recording_dot_ran?).to be false
    expect(Dir.glob('**/*.svg')).not_to be_empty
  end

  it 'should ignore a tool path from block attributes in SERVER mode' do
    dot = create_recording_dot

    render <<-eos, :safe => :server
[graphviz, format=svg, graphvizdot="#{dot}"]
----
digraph { a -> b }
----
    eos

    expect(recording_dot_ran?).to be false
  end

  it 'should ignore a tool path from the document header in a nested document in SERVER mode' do
    dot = create_recording_dot

    render <<-eos, :safe => :server
:graphvizdot: #{dot}

|===
a|
[graphviz, format=svg]
----
digraph { a -> b }
----
|===
    eos

    expect(recording_dot_ran?).to be false
  end

  it 'should use a tool path set through the API in SERVER mode' do
    dot = create_recording_dot

    render diagram_block(''), :safe => :server, :attributes => {'diagram-on-error' => 'abort', 'graphvizdot' => dot}

    expect(recording_dot_ran?).to be true
  end
end
