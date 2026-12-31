require_relative 'test_helper_methods'

require 'socket'

describe 'Diagram server URL attributes' do
  SERVER_SVG = '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"></svg>'

  # Starts an HTTP server on a free local port that answers every request with SERVER_SVG and records the
  # request lines it receives.
  around(:each) do |example|
    @requests = Queue.new
    server = TCPServer.new('127.0.0.1', 0)
    @server_url = "http://127.0.0.1:#{server.addr[1]}/"
    thread = Thread.new do
      loop do
        client = server.accept
        @requests << client.gets.strip
        while (line = client.gets) && line != "\r\n"
        end
        client.write "HTTP/1.1 200 OK\r\nContent-Type: image/svg+xml\r\nContent-Length: #{SERVER_SVG.bytesize}\r\nConnection: close\r\n\r\n#{SERVER_SVG}"
        client.close
      end
    end

    begin
      example.run
    ensure
      thread.kill
      server.close
    end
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

  it 'should use a server URL from the document header in SAFE mode' do
    render diagram_block(":diagram-server-url: #{@server_url}\n:diagram-server-type: kroki_io"), :safe => :safe

    expect(@requests.size).to eq 1
  end

  it 'should ignore a server URL from the document header in SERVER mode' do
    render diagram_block(":diagram-server-url: #{@server_url}\n:diagram-server-type: kroki_io"), :safe => :server

    expect(@requests.size).to eq 0
    expect(Dir.glob('**/*.svg')).not_to be_empty
  end

  it 'should ignore a server URL from block attributes in SERVER mode' do
    render <<-eos, :safe => :server
[graphviz, format=svg, server-url="#{@server_url}", server-type=kroki_io]
----
digraph { a -> b }
----
    eos

    expect(@requests.size).to eq 0
  end

  it 'should use a server URL set through the API in SERVER mode' do
    render diagram_block(':diagram-server-type: kroki_io'), :safe => :server, :attributes => {'diagram-on-error' => 'abort', 'diagram-server-url' => @server_url}

    expect(@requests.size).to eq 1
  end
end
