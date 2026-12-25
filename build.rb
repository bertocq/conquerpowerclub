# frozen_string_literal: true

# Static site generator for Conquer Power Club. Ruby standard library only.
#
#   ruby build.rb           # validates data/, then regenerates docs/ (published by GitHub Pages)
#   ruby build.rb --draft   # writes tmp/preview/ with ALL athletes (incl. no consent). Never publish.
#
# Optional: BUILD_DATE=YYYY-MM-DD overrides "today" (decides which events are upcoming).

require 'erb'
require 'json'
require 'date'
require 'fileutils'
require_relative 'tools/check_data'

ROOT = __dir__
DRAFT = ARGV.include?('--draft')
OUT_DIR = File.join(ROOT, DRAFT ? 'tmp/preview' : 'docs')
TEMPLATES = File.join(ROOT, 'templates')
BUILD_DATE = ENV['BUILD_DATE'] ? Date.iso8601(ENV['BUILD_DATE']) : Date.today

# ---------------------------------------------------------------------------
# Data model: loads data/*.json and derives every number shown on the site.
# Pages never hardcode numbers.
# ---------------------------------------------------------------------------
class Site
  LIFTS = %w[squat bench deadlift total].freeze
  LIFT_LABELS = { 'squat' => 'Sentadilla', 'bench' => 'Press banca', 'deadlift' => 'Peso muerto',
                  'total' => 'Total' }.freeze
  MEDAL_EMOJI = { 'gold' => '🥇', 'silver' => '🥈', 'bronze' => '🥉' }.freeze
  MEDAL_LABEL = { 'gold' => 'oro', 'silver' => 'plata', 'bronze' => 'bronce' }.freeze
  SEX_LABEL = { 'F' => 'Mujeres', 'M' => 'Hombres' }.freeze
  # IPF GL coefficients for classic (raw) powerlifting, SBD. results.json has no equipment field: the club
  # competes in classic, so every result is scored as classic.
  GL_COEFFICIENTS = { 'M' => [1199.72839, 1025.18162, 0.00921], 'F' => [610.32796, 1045.59282, 0.03048] }.freeze

  attr_reader :config, :draft, :today, :all_athletes, :athletes, :events, :results,
              :locations, :shop, :sponsor_tiers, :sponsors, :gear

  def initialize(data, draft:, today:)
    @draft = draft
    @today = today
    @config = data['site']
    @all_athletes = data['athletes']
    # Consent gate: the public site only shows listed athletes. The draft shows everyone.
    @athletes = draft ? @all_athletes : @all_athletes.select { |a| a['listed'] }
    visible = @athletes.to_h { |a| [a['id'], a] }
    @athlete_by_id = visible
    @events = data['events'].sort_by { |e| e['date'] }.reverse
    @event_by_id = @events.to_h { |e| [e['id'], e] }
    @results = data['results'].select { |r| visible.key?(r['athleteId']) }
                              .map { |r| r.merge('trophies' => Array(r['trophies'])) }
    @locations = data['locations'].sort_by { |l| l['hq'] ? 0 : 1 }
    @shop = data['shop']
    @sponsor_tiers = data['sponsors']['tiers']
    @sponsors = data['sponsors']['sponsors'].select { |s| s['visible'] }
    @gear = data['gear']
  end

  def athlete(id) = @athlete_by_id[id]
  def event(id) = @event_by_id[id]

  # An athlete gets a detail page only with explicit consent (profile: true). Draft: everyone.
  def profile_page?(athlete) = draft || athlete['profile'] == true
  # "Borrador" badge in the draft for anything the public build would not show.
  def draft_badge?(athlete) = draft && !(athlete['listed'] && athlete['profile'])
  def profile_athletes = athletes.select { |a| profile_page?(a) }

  def active?(athlete) = athlete['endYear'].nil?

  def upcoming_events = events.select { |e| Date.iso8601(e['date']) > today }.reverse
  def past_events = events.reject { |e| Date.iso8601(e['date']) > today }
  def organised_events = past_events.select { |e| e['organisedByClub'] }
  def attended_events = past_events.reject { |e| e['organisedByClub'] }

  # Chronological key of a result: event date, then event id (deterministic for same-day events).
  # Every "first" / "most recent" decision on the site goes through this key.
  def result_key(r) = [event(r['eventId'])['date'], r['eventId']]

  # Most recent first (date desc, then eventId desc).
  def results_for_athlete(id)
    results.select { |r| r['athleteId'] == id }.sort_by { |r| result_key(r) }.reverse
  end

  # Weight class of the most recent result that has one (date desc, then eventId desc).
  def latest_weight_class(list)
    list.select { |r| r['weightClass'] }.max_by { |r| result_key(r) }&.dig('weightClass')
  end

  def results_for_event(id)
    results.select { |r| r['eventId'] == id }
           .sort_by { |r| [Site.class_order(r['weightClass']), r['place'] || 99] }
  end

  # Totals only count when the athlete competed in full power (SBD).
  def self.counts_for?(result, lift)
    lift != 'total' || result['event'].nil? || result['event'].upcase == 'SBD'
  end

  # Best mark for a lift. On equal weight the FIRST time it was achieved wins (earliest date, then eventId),
  # whatever the order of results.json. Athlete bests, cards, profiles and club records all use this.
  def best_of(list, lift)
    r = list.select { |x| x[lift].is_a?(Numeric) && x[lift].positive? && Site.counts_for?(x, lift) }
            .min_by { |x| [-x[lift], *result_key(x)] }
    return nil unless r

    { value: r[lift], event: event(r['eventId']), athlete_id: r['athleteId'], weight_class: r['weightClass'] }
  end

  def bests(list) = LIFTS.to_h { |l| [l, best_of(list, l)] }

  # IPF GL points of one result (classic SBD): total * 100 / (A - B * e^(-C * bodyweight)), rounded to 2 decimals.
  # nil unless it is a full-power result with a total and a bodyweight.
  def gl_points(result)
    total = result['total']
    bw = result['bodyweight']
    sex = athlete(result['athleteId'])&.dig('sex')
    return nil unless total.is_a?(Numeric) && total.positive? && bw.is_a?(Numeric) && bw.positive?
    return nil unless Site.counts_for?(result, 'total') && GL_COEFFICIENTS.key?(sex)

    a, b, c = GL_COEFFICIENTS[sex]
    (total * 100.0 / (a - (b * Math.exp(-c * bw)))).round(2)
  end

  # Best GL score in a list of results, same shape as best_of ({value, event, ...}); first achieved wins ties.
  def best_gl(list)
    scored = list.filter_map { |r| (gl = gl_points(r)) && [gl, r] }
    gl, r = scored.min_by { |g, x| [-g, *result_key(x)] }
    return nil unless r

    { value: gl, event: event(r['eventId']), athlete_id: r['athleteId'], weight_class: r['weightClass'] }
  end

  def medals(list)
    c = { 'gold' => 0, 'silver' => 0, 'bronze' => 0 }
    list.each { |r| c[r['medal']] += 1 if r['medal'] }
    c.merge('total' => c.values.sum, 'trophies' => list.flat_map { |r| r['trophies'] }.uniq)
  end

  def summary(athlete)
    @summaries ||= {}
    @summaries[athlete['id']] ||= begin
      list = results_for_athlete(athlete['id'])
      {
        athlete: athlete,
        results: list,
        bests: bests(list),
        gl: best_gl(list),
        medals: medals(list),
        weight_class: latest_weight_class(list),
        competitions: list.map { |r| r['eventId'] }.uniq.size
      }
    end
  end

  # Athletes table: sex -> IPF class (of the most recent result) -> active first, then former.
  def athlete_groups
    athletes.map { |a| summary(a) }.group_by { |s| s[:athlete]['sex'] }
            .sort_by { |sex, _| sex == 'F' ? 0 : 1 }
            .map do |sex, list|
              classes = list.group_by { |s| s[:weight_class] }
                            .sort_by { |wc, _| Site.class_order(wc) }
                            .map { |wc, rows| [wc, rows.sort_by { |s| athlete_sort_key(s) }] }
              [sex, classes]
            end
  end

  def athlete_sort_key(s)
    [active?(s[:athlete]) ? 0 : 1, -(s[:bests]['total']&.dig(:value) || 0), s[:athlete]['name']]
  end

  # Club records: best lift per sex and weight class (the class of each result).
  def club_records
    results.group_by { |r| [athlete(r['athleteId'])['sex'], r['weightClass']] }
           .reject { |(_, wc), _| wc.nil? }
           .map { |(sex, wc), list| { sex: sex, weight_class: wc, bests: bests(list) } }
           .sort_by { |r| [r[:sex] == 'F' ? 0 : 1, Site.class_order(r[:weight_class])] }
  end

  def stats
    @stats ||= {
      athletes: athletes.size,
      active: athletes.count { |a| active?(a) },
      competitions: past_events.size,
      organised: organised_events.size,
      attended: attended_events.size,
      medals: medals(results),
      since: athletes.map { |a| a['startYear'] }.compact.min || config['foundedYear']
    }
  end

  # Most recent past event with photos (home "El club en acción" strip), or nil.
  # Home "El club en acción" strip when site.json "homePhotos" lists event photo files (any events, in order).
  def home_photos
    all = events.flat_map { |e| Array(e['photos']) }
    Array(config['homePhotos']).filter_map { |f| all.find { |ph| ph['file'] == f } }
  end

  # Prefer the latest event with featured photos (home strip), else the latest with any photos.
  def latest_photo_event
    past_events.find { |e| Array(e['photos']).any? { |ph| ph['featured'] } } ||
      past_events.find { |e| Array(e['photos']).any? }
  end

  def on_sale = shop.select { |s| s['status'] == 'on-sale' }
  def past_designs = shop.select { |s| s['status'] == 'past' }.sort_by { |s| -(s['year'] || 0) }

  def self.class_order(wc)
    return 9_999 if wc.nil?

    n = wc.delete('^0-9.').to_f
    wc.include?('+') ? n + 0.5 : n
  end
end

# ---------------------------------------------------------------------------
# View: helpers available inside every ERB template.
# ---------------------------------------------------------------------------
class View
  include ERB::Util

  MONTHS = %w[enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre].freeze
  GEAR_TIER_LABEL = { 'budget' => 'Económico', 'recommended' => 'Recomendado', 'best' => 'El mejor' }.freeze
  NAV = [
    ['club', 'club.html', 'Club'],
    ['atletas', 'atletas.html', 'Atletas'],
    ['eventos', 'eventos.html', 'Eventos'],
    ['tienda', 'tienda.html', 'Tienda'],
    ['patrocinadores', 'patrocinadores.html', 'Patrocinadores']
  ].freeze

  @cache = {}
  class << self
    attr_reader :cache
  end

  attr_reader :site, :root, :current

  def initialize(site, root:, current:)
    @site = site
    @root = root
    @current = current
  end

  def config = site.config
  def draft? = site.draft

  def render(template, locals = {})
    erb = (View.cache[template] ||= ERB.new(File.read(File.join(TEMPLATES, template)), trim_mode: '-').tap do |e|
      e.filename = File.join(TEMPLATES, template)
    end)
    b = binding
    locals.each { |k, v| b.local_variable_set(k, v) }
    erb.result(b)
  end

  def partial(name, **locals) = render("partials/_#{name}.erb", locals)

  # Relative URL to a page or file inside the site (works on file:// and under any sub-path).
  def u(path = 'index.html') = "#{root}#{path}"
  def img(path) = u("assets/img/#{path}")

  # <img> for a data photo ({file, alt}) with intrinsic size (avoids layout shift), lazy and async.
  def photo_tag(ph, cls: nil)
    size = View.image_size(ph['file'])
    attrs = [%(src="#{h img(ph['file'])}"), %(alt="#{h ph['alt']}")]
    attrs << %(width="#{size[0]}" height="#{size[1]}") if size
    attrs << %(class="#{h cls}") if cls
    "<img #{attrs.join(' ')} loading=\"lazy\" decoding=\"async\">"
  end

  # [width, height] of a JPEG under assets/img/ (reads the SOF marker), nil for other formats.
  def self.image_size(rel)
    @sizes ||= {}
    return @sizes[rel] if @sizes.key?(rel)

    @sizes[rel] = File.open(File.join(ROOT, 'assets', 'img', rel), 'rb') do |io|
      next nil unless io.read(2) == "\xFF\xD8".b

      size = nil
      until size || io.eof?
        next unless io.readbyte == 0xFF

        marker = io.readbyte
        marker = io.readbyte while marker == 0xFF
        next if marker == 0x01 || (0xD0..0xD8).cover?(marker)

        len = io.read(2).unpack1('n')
        if (0xC0..0xCF).cover?(marker) && ![0xC4, 0xC8, 0xCC].include?(marker)
          height, width = io.read(5).unpack('Cnn').drop(1)
          size = [width, height]
        else
          io.seek(len - 2, IO::SEEK_CUR)
        end
      end
      size
    end
  end

  def athlete_url(a) = u("atletas/#{a['id']}.html")
  def event_url(e) = u("eventos.html##{e['id']}")

  # Athlete name, linked to their page only when they have one.
  def athlete_link(a)
    name = h(a['name'])
    html = site.profile_page?(a) ? %(<a href="#{h athlete_url(a)}">#{name}</a>) : name
    html += ' <span class="badge badge--draft">Borrador</span>' if site.draft_badge?(a)
    html
  end

  def instagram_url(handle = config['instagramHandle']) = "https://www.instagram.com/#{handle}/"
  def instagram_dm_url(handle = config['instagramHandle']) = "https://ig.me/m/#{handle}"

  def whatsapp_url(text = nil)
    return nil unless config['whatsappNumber']

    "https://wa.me/#{config['whatsappNumber']}#{text ? "?text=#{url_encode(text)}" : ''}"
  end

  def osm_url(query) = "https://www.openstreetmap.org/search?query=#{url_encode(query)}"

  def number(v)
    return '—' if v.nil?

    s = v.to_f == v.to_i ? v.to_i.to_s : format('%.2f', v).sub(/0+\z/, '')
    int, dec = s.split('.')
    int = int.reverse.scan(/\d{1,3}/).join('.').reverse if int.length > 4
    dec ? "#{int},#{dec}" : int
  end

  def kg(v) = v.nil? ? '—' : "#{number(v)} kg"
  # IPF GL points, always with two decimals (e.g. "91,57").
  def gl(v) = v.nil? ? '—' : format('%.2f', v).tr('.', ',')
  def eur(v) = "#{number(v)} €"
  # Rounded shelf price in euros for gear recommendations, e.g. "~71 €".
  def approx_price(v) = "~#{eur(v.round)}"
  # Price of a gear.json option: "0 €" for what you already have, otherwise rounded ("~61 €").
  # Prices under 10 € keep one decimal ("~7,5 €"); the rest are rounded ("~71 €").
  def gear_price(v)
    return eur(0) if v.zero?

    v < 10 ? "~#{eur(v.round(1))}" : approx_price(v)
  end
  # gear.json items shown in one section of the "Empieza" page ("minimo", "material" or "competir").
  def gear_items(section) = site.gear['items'].select { |it| it['section'] == section }

  # One-off cost of a gear item for the totals: [once, cheapest, dearest] option price, nil when none has a price.
  def gear_cost(item)
    prices = item['options'].filter_map { |o| o['price'] }
    prices.empty? ? nil : ['once', prices.min.round, prices.max.round]
  end

  # Cost totals on the "Empieza" page. Each cost is [period, min, max]; periods are summed separately because
  # monthly fees, one-off purchases and yearly fees can't be added together. E.g. "95–100 €/mes + ~162 € una vez".
  COST_PERIODS = { 'month' => '/mes', 'once' => ' una vez', 'year' => '/año', 'comp' => ' por competición' }.freeze
  def cost_total(costs) = cost_parts(costs).join(' + ')

  def cost_parts(costs) = cost_amounts(costs).map { |period, amount| "#{amount}#{COST_PERIODS[period]}" }

  # Ordered [[period, "35–40 €"], ...] with the costs of each period summed (one-off amounts get a "~").
  def cost_amounts(costs)
    COST_PERIODS.keys.filter_map do |period|
      cs = costs.select { |c| c[0] == period }
      next if cs.empty?

      lo = cs.sum { |c| c[1] }
      hi = cs.sum { |c| c[2] }
      amount = lo == hi ? eur(lo) : "#{number(lo)}–#{eur(hi)}"
      [period, "#{period == 'once' ? '~' : ''}#{amount}"]
    end
  end

  def date(iso)
    return 'Fecha por confirmar' unless iso

    d = Date.iso8601(iso)
    "#{d.day} de #{MONTHS[d.month - 1]} de #{d.year}"
  end

  def class_label(wc)
    return '—' unless wc

    wc.include?('+') ? "#{wc.delete('+')}+ kg" : "#{wc.start_with?('-') ? wc : "-#{wc}"} kg"
  end

  def years_label(a) = "#{a['startYear']}–#{a['endYear'] || 'presente'}"

  def best_note(best) = best ? "#{best[:event]['name']} · #{date(best[:event]['date'])}" : ''
  # Short form for tight spaces (records): competition and year.
  def best_note_short(best) = best ? "#{best[:event]['name']} · #{best[:event]['date'][0, 4]}" : ''
  def glossary_url(anchor = 'glosario') = u("empieza.html##{anchor}")

  # Medal counts with screen-reader friendly labels. Empty string when there are none.
  def medal_summary(m, empty: '—')
    parts = %w[gold silver bronze].filter_map do |k|
      next if m[k].zero?

      %(<span class="medal"><span aria-hidden="true">#{Site::MEDAL_EMOJI[k]}</span> #{m[k]}) +
        %(<span class="visually-hidden"> de #{Site::MEDAL_LABEL[k]}</span></span>)
    end
    parts.empty? ? %(<span class="muted">#{h empty}</span>) : %(<span class="medals">#{parts.join(' ')}</span>)
  end

  def medal_icon(medal)
    return '' unless medal

    %(<span title="Medalla de #{Site::MEDAL_LABEL[medal]}"><span aria-hidden="true">#{Site::MEDAL_EMOJI[medal]}</span>) +
      %(<span class="visually-hidden">medalla de #{Site::MEDAL_LABEL[medal]}</span></span>)
  end

  def nav_current(key) = key == current ? ' aria-current="page"' : ''
end

# ---------------------------------------------------------------------------
# Build
# ---------------------------------------------------------------------------
data, errors = CheckData.run
unless errors.empty?
  warn "Build aborted: data check failed with #{errors.size} error(s):"
  errors.each { |e| warn "  - #{e}" }
  exit 1
end

site = Site.new(data, draft: DRAFT, today: BUILD_DATE)

PAGES = [
  { out: 'index.html', tpl: 'index', nav: 'inicio', title: nil },
  { out: 'club.html', tpl: 'club', nav: 'club', title: 'El club',
    description: 'Quiénes somos y dónde entrenamos: gimnasios Conquer de Oviedo (sede), Gijón y León. Cómo hacerte del club.' },
  { out: 'empieza.html', tpl: 'empieza', nav: 'empieza', title: 'Empieza en el powerlifting',
    description: 'Cómo empezar en el powerlifting con Conquer Power Club: pasos, material, costes, tu primera competición y preguntas frecuentes.' },
  { out: 'atletas.html', tpl: 'atletas', nav: 'atletas', title: 'Atletas',
    description: 'Atletas de Conquer Power Club: mejores marcas en competición oficial, medallas y récords del club.' },
  { out: 'eventos.html', tpl: 'eventos', nav: 'eventos', title: 'Eventos',
    description: 'Campeonatos organizados por Conquer Power Club y competiciones AEP en las que ha participado el club.' },
  { out: 'tienda.html', tpl: 'tienda', nav: 'tienda', title: 'Tienda',
    description: 'Camisetas y sudaderas de Conquer Power Club. Reserva por Instagram.' },
  { out: 'patrocinadores.html', tpl: 'patrocinadores', nav: 'patrocinadores', title: 'Patrocinadores',
    description: 'Negocios que apoyan a Conquer Power Club y cómo patrocinar al club.' },
  # GitHub Pages serves 404.html at the missing URL itself, so relative links would break at nested paths:
  # this page alone uses absolute links built from site.json "basePath".
  { out: '404.html', tpl: '404', nav: nil, title: 'Página no encontrada', absolute: true, noindex: true }
].freeze

def write_page(site, out:, tpl:, nav:, title:, description: nil, locals: {}, absolute: false, noindex: false)
  root = absolute ? site.config['basePath'] : '../' * out.count('/')
  view = View.new(site, root: root, current: nav)
  content = view.render("pages/#{tpl}.erb", locals)
  html = view.render('layout.erb', content: content, title: title, noindex: noindex,
                                   description: description || site.config['description'])
  path = File.join(OUT_DIR, out)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, html)
end

FileUtils.rm_rf(OUT_DIR)
FileUtils.mkdir_p(OUT_DIR)
FileUtils.mkdir_p(File.join(OUT_DIR, 'assets'))
FileUtils.cp_r(File.join(ROOT, 'assets', 'css'), File.join(OUT_DIR, 'assets'))
FileUtils.cp_r(File.join(ROOT, 'assets', 'img'), File.join(OUT_DIR, 'assets'))
FileUtils.cp_r(File.join(ROOT, 'assets', 'fonts'), File.join(OUT_DIR, 'assets'))
FileUtils.cp_r(File.join(ROOT, 'assets', 'video'), File.join(OUT_DIR, 'assets'))
Dir.glob(File.join(OUT_DIR, '**', '.DS_Store')).each { |f| File.delete(f) }
File.write(File.join(OUT_DIR, '.nojekyll'), '')

PAGES.each { |p| write_page(site, **p) }
site.profile_athletes.each do |a|
  write_page(site, out: "atletas/#{a['id']}.html", tpl: 'atleta', nav: 'atletas', title: a['name'],
                   description: "#{a['name']}: mejores marcas e historial de competición con #{site.config['name']}.",
                   locals: { s: site.summary(a) })
end

st = site.stats
m = st[:medals]
puts "#{DRAFT ? 'DRAFT preview' : 'Site'} built in #{OUT_DIR.sub("#{ROOT}/", '')}/ (date #{BUILD_DATE})"
puts "  athletes: #{st[:athletes]} · competitions: #{st[:competitions]} · organised: #{st[:organised]} · " \
     "medals: #{m['total']} (#{m['gold']} gold, #{m['silver']} silver, #{m['bronze']} bronze) · " \
     "upcoming: #{site.upcoming_events.size} · athlete pages: #{site.profile_athletes.size}"
puts '  Draft preview: do NOT publish this folder.' if DRAFT
