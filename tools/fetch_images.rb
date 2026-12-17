# Prepares every image used by the content:
#   assets/img/<name>-800.avif, <name>-1600.avif  (main, very small; encoded locally with macOS sips)
#   assets/img/<name>-800.webp                    (fallback for old browsers, from the Wix CDN)
# and records their sizes in content/images.json. Existing files are skipped.
# Run: ruby -Eutf-8 tools/fetch_images.rb
require 'json'
require 'net/http'
require 'uri'
require 'fileutils'

ROOT  = File.expand_path('..', __dir__)
DIR   = File.join(ROOT, 'assets/img')
CACHE = File.join(ROOT, '.cache/img-src')
DB    = File.join(ROOT, 'content/images.json')
AVIF_Q = 55
SIPS = system('which sips > /dev/null 2>&1')

def collect(obj, out)
  case obj
  when Hash then obj.each { |k, v| k == 'img' && v.is_a?(String) ? out << v : collect(v, out) }
  when Array then obj.each { |v| collect(v, out) }
  when String then out << obj if obj =~ /\A[0-9a-f]{6}_[0-9a-f]{32}~mv2\.\w+\z|\A[0-9a-f]{32}\.\w+\z/
  end
end

ids = []
bundle = File.join(ROOT, 'content/pages.json')
pages = File.exist?(bundle) ? JSON.parse(File.read(bundle)) : Dir[File.join(ROOT, 'content/pages/*.json')].map { |f| JSON.parse(File.read(f)) }
collect(pages, ids)
collect(JSON.parse(File.read(File.join(ROOT, 'content/site.json'))), ids)
ids = ids.uniq

def name_for(id) (id[/([0-9a-f]{32})/, 1] || id.gsub(/[^0-9a-zA-Z]/, ''))[0, 14] end

# Big hero photos that also get a 2560 px version (site.json -> "xl")
XL = JSON.parse(File.read(File.join(ROOT, 'content/site.json')))['xl'] || []
# Raise VERSION to re-create every photo from scratch on the next run
VERSION = '2'
MARK = File.join(DIR, '.version')
FRESH = File.exist?(MARK) && File.read(MARK).strip == VERSION

def ready?(id, db)
  name = name_for(id)
  return false unless FRESH && db[id] && db[id]['name'] == name
  return false if XL.include?(id) && !db[id]['xl']
  sizes = %w[800.webp 800.avif 1600.avif] + (db[id]['xl'] ? %w[2560.avif] : [])
  sizes.all? { |x| File.size?(File.join(DIR, "#{name}-#{x}")) }
end

# --check: print how many images still need preparing (0 = nothing to download/encode)
if ARGV.include?('--check')
  known = File.exist?(DB) ? JSON.parse(File.read(DB)) : {}
  puts ids.count { |id| !ready?(id, known) }
  exit
end

def webp_info(path)
  b = File.binread(path, 30)
  case b[12, 4]
  when 'VP8 ' then [b[26, 2].unpack1('v') & 0x3fff, b[28, 2].unpack1('v') & 0x3fff, false]
  when 'VP8L' then v = b[21, 4].unpack1('V'); [(v & 0x3fff) + 1, ((v >> 14) & 0x3fff) + 1, true]
  when 'VP8X'
    w = b[24, 3].unpack('C3'); h = b[27, 3].unpack('C3')
    [(w[0] | w[1] << 8 | w[2] << 16) + 1, (h[0] | h[1] << 8 | h[2] << 16) + 1, (b[20].ord & 0x10) != 0]
  end
end

def get(url, path)
  return true if File.exist?(path) && File.size(path) > 0
  res = Net::HTTP.get_response(URI(url))
  raise "HTTP #{res.code} #{url}" unless res.is_a?(Net::HTTPSuccess)
  File.binwrite(path, res.body)
end

FileUtils.rm_rf(DIR) unless FRESH
FileUtils.mkdir_p([DIR, CACHE])
old = File.exist?(DB) ? JSON.parse(File.read(DB)) : {}
db = {}
queue = Queue.new; ids.each { |id| queue << id }
failed = []; mutex = Mutex.new
cdn = 'https://static.wixstatic.com/media'
threads = 6.times.map do
  # every variable of the block is declared thread-local (|;...|): sharing one mixes the photos up
  Thread.new do |;id, n, fb, probe, w, h, alpha, ew, eh, src, tries, xw, xsrc, tmp, out, args, geo, xh|
    loop do
      id = begin queue.pop(true) rescue break end
      n = name_for(id)
      # already prepared earlier (e.g. stored in the repository): reuse, no download
      if ready?(id, old)
        mutex.synchronize { db[id] = old[id] }
        next
      end
      tries = 0
      begin
        fb = File.join(DIR, "#{n}-800.webp")
        get("#{cdn}/#{id}/v1/fit/w_800,h_800,q_75/i.webp", fb)
        probe = File.join(CACHE, "#{n}-probe.webp")
        get("#{cdn}/#{id}/v1/fit/w_1600,h_1600,q_75/i.webp", probe)
        w, h, alpha = webp_info(probe)
        # Chrome shows large AVIFs with an odd side as blank: keep the big version even-sized
        ew = w - w % 2; eh = h - h % 2
        src = File.join(CACHE, "#{n}-1600.#{alpha ? 'png' : 'jpg'}")
        get("#{cdn}/#{id}/v1/fit/w_1600,h_1600,q_92/i.#{alpha ? 'png' : 'jpg'}", src)
        [[1600, nil], [800, 800]].each do |size, resize|
          out = File.join(DIR, "#{n}-#{size}.avif")
          next if File.exist?(out) && File.size(out) > 0
          if SIPS
            args = ['sips', '-s', 'format', 'avif', '-s', 'formatOptions', AVIF_Q.to_s]
            args += ['-Z', resize.to_s] if resize && [w, h].max > resize
            args += ['-z', eh.to_s, ew.to_s] if size == 1600 && (ew != w || eh != h)
            system(*args, src, '--out', out, out: File::NULL, err: File::NULL) or raise "sips failed #{id}"
          else
            # Linux (GitHub Actions): ImageMagick resizes, avifenc encodes
            tmp = File.join(CACHE, "#{n}-#{size}.png")
            geo = size == 1600 ? "#{ew}x#{eh}!" : "#{resize}x#{resize}>"
            system('convert', src, '-resize', geo, tmp, err: File::NULL) or raise "convert failed #{id}"
            system('avifenc', '-q', AVIF_Q.to_s, '-y', '420', '-s', '6', '-j', '1', tmp, out, out: File::NULL) or raise "avifenc failed #{id}"
            File.delete(tmp)
          end
        end
        xw = nil
        if XL.include?(id)
          xsrc = File.join(CACHE, "#{n}-2560.jpg")
          get("#{cdn}/#{id}/v1/fit/w_2560,h_2560,q_92/i.jpg", xsrc)
          tmp = File.join(CACHE, "#{n}-2560.png"); out = File.join(DIR, "#{n}-2560.avif")
          if SIPS
            xw = `sips -g pixelWidth "#{xsrc}"`[/pixelWidth: (\d+)/, 1].to_i
            xh = `sips -g pixelHeight "#{xsrc}"`[/pixelHeight: (\d+)/, 1].to_i
            xw -= xw % 2
            system('sips', '-s', 'format', 'avif', '-s', 'formatOptions', '50', '-z', (xh - xh % 2).to_s, xw.to_s, xsrc, '--out', out, out: File::NULL, err: File::NULL) or raise "sips xl #{id}"
          else
            xw, xh = `identify -format '%w %h' "#{xsrc}"`.split.map(&:to_i)
            xw -= xw % 2
            system('convert', xsrc, '-resize', "#{xw}x#{xh - xh % 2}!", tmp, err: File::NULL) or raise "convert xl #{id}"
            system('avifenc', '-q', '50', '-y', '420', '-s', '6', '-j', '1', tmp, out, out: File::NULL) or raise "avifenc xl #{id}"
            File.delete(tmp)
          end
        end
        mutex.synchronize { db[id] = { 'name' => n, 'w' => ew, 'h' => eh, 'alpha' => alpha }.merge(xw ? { 'xl' => xw } : {}) }
      rescue => e
        tries += 1
        if tries < 4
          sleep tries * 2
          retry
        end
        mutex.synchronize { failed << "#{id}: #{e.message}" }
      end
    end
  end
end
threads.each(&:join)
db = db.sort.to_h
File.write(DB, JSON.pretty_generate(db) + "\n")
# remove files of images no longer used
keep = db.values.map { |v| v['name'] }
Dir[File.join(DIR, '*')].each { |f| File.delete(f) unless keep.include?(File.basename(f)[/\A[^-]+/]) }
puts "images: #{ids.size}, ready: #{db.size}, failed: #{failed.size}"
puts failed.first(10)
abort 'Не всі фото готові — сайт не публікуємо' unless failed.empty?
File.write(MARK, VERSION)
