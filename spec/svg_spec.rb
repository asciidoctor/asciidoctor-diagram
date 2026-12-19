require_relative 'test_helper_methods'

describe Asciidoctor::Diagram::SVG do
  def svg_with(attributes)
    return "<svg #{attributes}><rect width=\"1\" height=\"1\"/></svg>"
  end

  # Returns [svg_text, width, height], exactly like the production method.
  def post_process(svg_text)
    return Asciidoctor::Diagram::SVG.post_process_image(svg_text, false)
  end

  def root_element(svg_text)
    return REXML::Document.new(svg_text).root
  end

  describe 'VIEWBOX_REGEX' do
    def parse_viewbox(text)
      return Asciidoctor::Diagram::SVG::VIEWBOX_REGEX.match(text)
    end
    
    valid_viewboxes = [
      # given viewBox            expected values
      ['0 0 100 50',             '0',    '0',     '100',    '50'],
      ['0,0,100,50',             '0',    '0',     '100',    '50'],
      ['0,0,100, 50',            '0',    '0',     '100',    '50'],
      ['0,0,100 ,50',            '0',    '0',     '100',    '50'],
      ['0,0,100 , 50',           '0',    '0',     '100',    '50'],
      ['0,0,100,50',             '0',    '0',     '100',    '50'],
      ['0, 0,100,50',            '0',    '0',     '100',    '50'],
      ['0 , 0,100,50',           '0',    '0',     '100',    '50'],
      ['0 ,0,100,50',            '0',    '0',     '100',    '50'],
      [' 0,0,100,50',            '0',    '0',     '100',    '50'],
      ['0, 0, 100, 60',          '0',    '0',     '100',    '60'],
      ['0 ,0 ,100 ,50',          '0',    '0',     '100',    '50'],
      ['0,0 100 50',             '0',    '0',     '100',    '50'],
      ['  0   0  100  50  ',     '0',    '0',     '100',    '50'],
      ['-10 -20.5 100.25 50',    '-10',  '-20.5', '100.25', '50'],
      ['-10,-20.5,100.25,50',    '-10',  '-20.5', '100.25', '50'],
    ]

    valid_viewboxes.each do |viewbox, min_x, min_y, width, height|
      it "parses '#{viewbox}'" do
        match = parse_viewbox(viewbox)

        expect(match).not_to be_nil
        expect(match[:min_x]).to eq(min_x)
        expect(match[:min_y]).to eq(min_y)
        expect(match[:width]).to eq(width)
        expect(match[:height]).to eq(height)
      end
    end

    invalid_viewboxes = [
      # given viewBox      reason for the error
      ['0 0',              'only two values'],
      ['0 0 100',          'only three values'],
      ['0 0 100 50 10',    'five values'],
      ['0 0 -100 50',      'negative width'],
      ['0,,0,100,50',      'double comma'],
      ['',                 'empty'],
    ]

    invalid_viewboxes.each do |viewbox, reason|
      it "rejects '#{viewbox}' (#{reason})" do
        match = parse_viewbox(viewbox)

        expect(match).to be_nil
      end
    end
  end

end
