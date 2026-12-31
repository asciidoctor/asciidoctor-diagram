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

  it 'should use a server URL from the document header in SAFE mode without a warning' do
    warnings = render diagram_block(":diagram-server-url: #{@server_url}\n:diagram-server-type: kroki_io"), :safe => :safe

    expect(@requests.size).to eq 1
    expect(warnings).to be_empty
  end

  it 'should use a server URL from the document header in SERVER mode with a deprecation warning' do
    warnings = render diagram_block(":diagram-server-url: #{@server_url}\n:diagram-server-type: kroki_io"), :safe => :server

    expect(@requests.size).to eq 1
    expect(warnings).to include(a_string_including("'server-url'", 'asciidoctor-diagram 4.0 will ignore it'))
  end

  it 'should use a server URL from block attributes in SERVER mode with a deprecation warning' do
    warnings = render <<-eos, :safe => :server
[graphviz, format=svg, server-url="#{@server_url}", server-type=kroki_io]
----
digraph { a -> b }
----
    eos

    expect(@requests.size).to eq 1
    expect(warnings).to include(a_string_including("'server-url'", 'asciidoctor-diagram 4.0 will ignore it'))
  end

  it 'should use a server URL set through the API in SERVER mode without a warning' do
    warnings = render diagram_block(':diagram-server-type: kroki_io'), :safe => :server, :attributes => {'diagram-on-error' => 'abort', 'diagram-server-url' => @server_url}

    expect(@requests.size).to eq 1
    expect(warnings).to be_empty
  end
end
