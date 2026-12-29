# The order a store screenshot set should have: by file name, which deliver
# uploads as iphone-01-browser.png, iphone-02-text.png, ...
module ScreenshotOrder
  module_function

  # The set's ids in file name order. Takes anything with id and file_name.
  def ordered(shots)
    shots.sort_by { |shot| [shot.file_name.to_s, shot.id] }.map(&:id)
  end

  # The files a set has no picture of, by name.
  def missing(shots, files)
    names = shots.map { |shot| shot.file_name.to_s }
    files.reject { |file| names.include?(File.basename(file)) }.sort
  end

  # What is wrong with a set, as messages; none when it is whole and in order.
  def problems(shots, expected)
    names = shots.map { |shot| shot.file_name.to_s }
    found = []
    found << "#{shots.size} screenshots, not #{expected}" if shots.size != expected
    doubles = names.select { |name| names.count(name) > 1 }.uniq
    found << "#{doubles.join(', ')} more than once" unless doubles.empty?
    found << "out of order: #{names.join(', ')}" if shots.map(&:id) != ordered(shots)
    found
  end
end
