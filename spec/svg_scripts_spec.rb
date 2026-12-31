require_relative 'test_helper_methods'

describe 'Scripts in SVG diagrams', :broken_on_windows do
  SVG_WITH_SCRIPTS = <<-eos
<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="100" height="50" onload="alert(1)">
  <script>alert(2)</script>
  <a xlink:href="javascript:alert(3)"><text>javascript link</text></a>
  <a xlink:href="https://example.com/"><text>diagram label</text></a>
</svg>
  eos

  # A stand-in for dot that ignores its input and writes SVG_WITH_SCRIPTS to the file named by its -o<file> argument.
  def create_scripted_dot
    script = File.expand_path('scripted-dot')
    File.write(script, "#!/bin/sh\ncat > /dev/null\nout=\"${1#-o}\"\ncat > \"$out\" <<'EOF'\n#{SVG_WITH_SCRIPTS}EOF\n")
    File.chmod(0755, script)
    script
  end

  # Converts a diagram whose block has the given extra attributes, such as 'svg-type=interactive', and
  # returns the generated SVG.
  def render(safe_mode, block_attributes = nil)
    doc = <<-eos
[graphviz, target=diagram, format=svg#{block_attributes ? ", #{block_attributes}" : ''}]
----
digraph { a -> b }
----
    eos
    ::Asciidoctor.load(StringIO.new(doc), :safe => safe_mode, :attributes => {'diagram-on-error' => 'abort', 'graphvizdot' => create_scripted_dot})
    File.read('diagram.svg')
  end

  it 'should keep scripts in UNSAFE mode' do
    svg = render(:unsafe)

    expect(svg).to include("alert(2)")
    expect(svg).to include("alert(1)")
    expect(svg).to include("alert(3)")
  end

  it 'should remove scripts from static SVG in SAFE mode and keep the rest of the diagram' do
    svg = render(:safe)

    expect(svg).not_to include('alert(')
    expect(svg).to include('diagram label')
    expect(svg).to include('https://example.com/')
  end

  it 'should remove scripts from inline SVG in SAFE mode' do
    svg = render(:safe, 'opts=inline')

    expect(svg).not_to include('alert(')
  end

  it 'should keep scripts in interactive SVG in SERVER mode' do
    svg = render(:server, 'svg-type=interactive')

    expect(svg).to include("alert(2)")
  end

  it 'should remove scripts from interactive SVG in SECURE mode' do
    svg = render(:secure, 'svg-type=interactive')

    expect(svg).not_to include('alert(')
  end

  it 'should remove scripts in SAFE mode from a diagram generated earlier in UNSAFE mode' do
    render(:unsafe)

    svg = render(:safe)

    expect(svg).not_to include('alert(')
  end
end
