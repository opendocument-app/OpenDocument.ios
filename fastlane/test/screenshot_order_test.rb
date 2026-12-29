# ruby fastlane/test/screenshot_order_test.rb
require "minitest/autorun"
require_relative "../screenshot_order"

class ScreenshotOrderTest < Minitest::Test
  Shot = Struct.new(:id, :file_name)

  def set(*names)
    names.each_with_index.map { |name, index| Shot.new("id#{index}", name) }
  end

  def test_sorts_by_file_name
    shots = set("iphone-03-sheet.png", "iphone-01-browser.png", "iphone-02-text.png")
    assert_equal %w[id1 id2 id0], ScreenshotOrder.ordered(shots)
  end

  def test_a_whole_set_in_order_has_no_problems
    shots = set("ipad-01-browser.png", "ipad-02-text.png", "ipad-03-sheet.png")
    assert_empty ScreenshotOrder.problems(shots, 3)
  end

  def test_a_shuffled_set_is_out_of_order
    shots = set("ipad-02-text.png", "ipad-01-browser.png", "ipad-03-sheet.png")
    assert_equal ["out of order: ipad-02-text.png, ipad-01-browser.png, ipad-03-sheet.png"],
                 ScreenshotOrder.problems(shots, 3)
  end

  def test_a_short_set_is_short
    shots = set("ipad-01-browser.png", "ipad-02-text.png")
    assert_equal ["2 screenshots, not 3"], ScreenshotOrder.problems(shots, 3)
  end

  def test_finds_the_files_a_set_lacks
    shots = set("ipad-01-browser.png", "ipad-03-sheet.png")
    files = %w[/tmp/de/ipad-03-sheet.png /tmp/de/ipad-02-text.png /tmp/de/ipad-01-browser.png]
    assert_equal %w[/tmp/de/ipad-02-text.png], ScreenshotOrder.missing(shots, files)
    assert_empty ScreenshotOrder.missing(shots, files.first(1))
  end

  def test_a_picture_twice_is_reported
    shots = set("ipad-01-browser.png", "ipad-01-browser.png", "ipad-02-text.png")
    assert_equal ["ipad-01-browser.png more than once"], ScreenshotOrder.problems(shots, 3)
  end

  def test_reordering_fixes_it
    shots = set("iphone-02-text.png", "iphone-01-browser.png")
    fixed = ScreenshotOrder.ordered(shots).map { |id| shots.find { |shot| shot.id == id } }
    assert_empty ScreenshotOrder.problems(fixed, 2)
  end
end
