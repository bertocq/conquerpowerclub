# frozen_string_literal: true

# Validates the JSON files in data/. Ruby standard library only.
#
#   ruby tools/check_data.rb      # exit 0 if everything is fine, 1 otherwise
#
# build.rb runs these checks first and aborts on any error.

require 'json'
require 'date'

module CheckData
  ROOT = File.expand_path('..', __dir__)
  DATA_DIR = File.join(ROOT, 'data')
  IMG_DIR = File.join(ROOT, 'assets', 'img')

  FILES = %w[site athletes events results locations shop sponsors gear].freeze
  GEAR_TIERS = %w[budget recommended best].freeze
  GEAR_SECTIONS = %w[minimo material competir].freeze

  # IPF weight classes. -53 (M) and -43 (F) are only for sub-juniors and juniors.
  WEIGHT_CLASSES = {
    'M' => %w[-53 -59 -66 -74 -83 -93 -105 -120 120+],
    'F' => %w[-43 -47 -52 -57 -63 -69 -76 -84 84+]
  }.freeze
  YOUTH_ONLY = { 'M' => '-53', 'F' => '-43' }.freeze
  YOUTH_DIVISION = /\A(sub-?junior|junior)/i

  MEDALS = [nil, 'gold', 'silver', 'bronze'].freeze
  DATE_RE = /\A\d{4}-\d{2}-\d{2}\z/

  module_function

  # Returns [data_hash, errors_array]. data_hash is nil when a file does not parse.
  def run(data_dir = DATA_DIR)
    errors = []
    data = {}
    FILES.each do |name|
      path = File.join(data_dir, "#{name}.json")
      unless File.exist?(path)
        errors << "#{name}.json: file not found"
        next
      end
      begin
        data[name] = JSON.parse(File.read(path))
      rescue JSON::ParserError => e
        errors << "#{name}.json: invalid JSON (#{e.message.lines.first&.strip})"
      end
    end
    return [nil, errors] unless errors.empty?

    check_site(data['site'], errors)
    athlete_ids = check_athletes(data['athletes'], errors)
    event_ids = check_events(data['events'], errors)
    check_results(data['results'], data['athletes'], athlete_ids, event_ids, errors)
    check_team_photo(data['site'], event_ids, errors)
    check_page_photos(data['site'], event_ids, errors)
    check_home_photos(data['site'], data['events'], errors)
    check_simple_list('locations', data['locations'], errors)
    check_shop(data['shop'], errors)
    check_sponsors(data['sponsors'], errors)
    check_gear(data['gear'], errors)
    [data, errors]
  end

  def valid_date?(value)
    return false unless value.is_a?(String) && value.match?(DATE_RE)

    Date.iso8601(value)
    true
  rescue Date::Error
    false
  end

  def bool?(value) = [true, false].include?(value)

  def check_unique_ids(file, list, errors)
    ids = []
    list.each_with_index do |item, i|
      id = item.is_a?(Hash) ? item['id'] : nil
      if !id.is_a?(String) || id.strip.empty?
        errors << "#{file}[#{i}]: missing \"id\""
      elsif !id.match?(/\A[a-z0-9][a-z0-9-]*\z/)
        errors << "#{file}: id \"#{id}\" must use only lowercase letters, digits and hyphens"
      end
      ids << id
    end
    ids.compact.tally.each { |id, n| errors << "#{file}: duplicate id \"#{id}\" (#{n} times)" if n > 1 }
    ids.compact
  end

  def check_image(file, label, rel, errors)
    return if rel.nil?

    if !rel.is_a?(String) || rel.start_with?('/') || rel.include?('..')
      errors << "#{file}: #{label}: image path must be relative to assets/img/ (got #{rel.inspect})"
    elsif !File.exist?(File.join(IMG_DIR, rel))
      errors << "#{file}: #{label}: image assets/img/#{rel} not found"
    end
  end

  def check_photos(file, label, photos, errors)
    unless photos.is_a?(Array)
      errors << "#{file}: #{label}: \"photos\" must be an array"
      return
    end
    photos.each_with_index do |ph, i|
      unless ph.is_a?(Hash) && ph['file'].is_a?(String) && ph['alt'].is_a?(String) && !ph['alt'].strip.empty?
        errors << "#{file}: #{label}: photos[#{i}] needs \"file\" and a non-empty \"alt\""
        next
      end
      check_image(file, "#{label} photos[#{i}]", ph['file'], errors)
      if ph['credit'] && !(ph['credit'].is_a?(String) && ph['credit'].match?(/\A[a-z0-9._]+\z/))
        errors << "#{file}: #{label}: photos[#{i}] \"credit\" must be an Instagram handle without @ (or omitted)"
      end
      if ph.key?('featured') && !bool?(ph['featured'])
        errors << "#{file}: #{label}: photos[#{i}] \"featured\" must be true or false"
      end
    end
  end

  def check_site(site, errors)
    unless site.is_a?(Hash)
      errors << 'site.json: must be an object'
      return
    end
    %w[name tagline description hqCity instagramHandle].each do |k|
      errors << "site.json: \"#{k}\" is required" unless site[k].is_a?(String) && !site[k].empty?
    end
    if site['whatsappNumber'] && !site['whatsappNumber'].to_s.match?(/\A\d{8,15}\z/)
      errors << 'site.json: "whatsappNumber" must be digits only in international format (e.g. "34600000000") or null'
    end
    if site['email'] && !site['email'].to_s.match?(/\A[^@\s]+@[^@\s]+\.[^@\s]+\z/)
      errors << 'site.json: "email" is not a valid address'
    end
    unless site['basePath'].is_a?(String) && site['basePath'].match?(%r{\A/([^/\s]+/)*\z})
      errors << 'site.json: "basePath" must be the URL path where the site is served, starting and ending with "/" (e.g. "/conquerpowerclub/" or "/")'
    end
    pricing = site['pricing']
    pricing_keys = %w[kitMin kitMax aepLicence firstCompAep3 gymMonthlyMin gymMonthlyMax coachMonthly]
    unless pricing.is_a?(Hash) && pricing_keys.all? { |k| pricing[k].is_a?(Numeric) }
      errors << "site.json: \"pricing\" needs numeric #{pricing_keys.join(', ')}"
    end
  end

  # Optional club group photo shown on the club page: {file, alt, eventId (or null)}.
  def check_team_photo(site, event_ids, errors)
    tp = site.is_a?(Hash) ? site['teamPhoto'] : nil
    return if tp.nil?
    return errors << 'site.json: "teamPhoto" must be null or {file, alt, eventId}' unless tp.is_a?(Hash)

    check_photos('site.json', '"teamPhoto"', [tp], errors)
    if tp['eventId'] && !event_ids.include?(tp['eventId'])
      errors << "site.json: \"teamPhoto\": eventId \"#{tp['eventId']}\" not found in events.json"
    end
  end

  # Optional home strip: "homePhotos": ordered list of files that must exist in some event's "photos".
  def check_home_photos(site, events, errors)
    list = site.is_a?(Hash) ? site['homePhotos'] : nil
    return if list.nil?
    return errors << 'site.json: "homePhotos" must be an array of photo files' unless list.is_a?(Array)

    known = Array(events).flat_map { |e| e.is_a?(Hash) ? Array(e['photos']) : [] }.map { |ph| ph.is_a?(Hash) ? ph['file'] : nil }
    list.each do |f|
      errors << "site.json: \"homePhotos\": \"#{f}\" is not in any event's photos in events.json" unless known.include?(f)
    end
  end

  # Optional per-page photos: {"atletas"|"club"|"empieza"|"eventos": {file, alt, eventId}}. "club" goes in the
  # club page's "Cómo hacerte del club" section; the others under the page header.
  def check_page_photos(site, event_ids, errors)
    pp = site.is_a?(Hash) ? site['pagePhotos'] : nil
    return if pp.nil?
    return errors << 'site.json: "pagePhotos" must be null or an object' unless pp.is_a?(Hash)

    pp.each do |page, ph|
      unless %w[atletas club comunidad empieza eventos].include?(page)
        errors << "site.json: \"pagePhotos\": unknown page \"#{page}\" (use atletas, club, comunidad, empieza or eventos)"
        next
      end
      next errors << "site.json: \"pagePhotos\".#{page} must be {file, alt, eventId}" unless ph.is_a?(Hash)

      check_photos('site.json', "\"pagePhotos\".#{page}", [ph], errors)
      if ph['eventId'] && !event_ids.include?(ph['eventId'])
        errors << "site.json: \"pagePhotos\".#{page}: eventId \"#{ph['eventId']}\" not found in events.json"
      end
    end
  end

  def check_athletes(list, errors)
    unless list.is_a?(Array)
      errors << 'athletes.json: must be an array'
      return []
    end

    ids = check_unique_ids('athletes.json', list, errors)
    list.each do |a|
      next unless a.is_a?(Hash)

      tag = "athletes.json: \"#{a['id']}\""
      errors << "#{tag}: \"name\" is required" unless a['name'].is_a?(String) && !a['name'].strip.empty?
      errors << "#{tag}: \"sex\" must be \"M\" or \"F\"" unless %w[M F].include?(a['sex'])
      errors << "#{tag}: \"startYear\" must be a year" unless a['startYear'].is_a?(Integer)
      unless a['endYear'].nil? || a['endYear'].is_a?(Integer)
        errors << "#{tag}: \"endYear\" must be a year or null (null = active)"
      end
      if a['startYear'].is_a?(Integer) && a['endYear'].is_a?(Integer) && a['endYear'] < a['startYear']
        errors << "#{tag}: \"endYear\" is before \"startYear\""
      end
      %w[listed profile].each do |k|
        errors << "#{tag}: \"#{k}\" must be true or false" unless bool?(a[k])
      end
      if a['profile'] == true && a['listed'] != true
        errors << "#{tag}: \"profile\": true requires \"listed\": true"
      end
      if a['instagram'] && !a['instagram'].to_s.match?(/\A[A-Za-z0-9._]+\z/)
        errors << "#{tag}: \"instagram\" must be the handle only, without @ or URL"
      end
      errors << "#{tag}: \"bio\" must be text or null" unless a['bio'].nil? || a['bio'].is_a?(String)
      check_photos('athletes.json', "\"#{a['id']}\"", a['photos'] || [], errors)
      %w[active publish].each do |old|
        errors << "#{tag}: field \"#{old}\" is no longer used (use endYear / listed / profile)" if a.key?(old)
      end
    end
    ids
  end

  def check_events(list, errors)
    unless list.is_a?(Array)
      errors << 'events.json: must be an array'
      return []
    end

    ids = check_unique_ids('events.json', list, errors)
    list.each do |e|
      next unless e.is_a?(Hash)

      tag = "events.json: \"#{e['id']}\""
      errors << "#{tag}: \"name\" is required" unless e['name'].is_a?(String) && !e['name'].empty?
      errors << "#{tag}: \"date\" must be a valid YYYY-MM-DD date (got #{e['date'].inspect})" unless valid_date?(e['date'])
      errors << "#{tag}: \"organisedByClub\" must be true or false" unless bool?(e['organisedByClub'])
      check_photos('events.json', "\"#{e['id']}\"", e['photos'] || [], errors)
      stats = e['stats']
      unless stats.nil? || (stats.is_a?(Hash) && stats.values.all? { |v| v.nil? || v.is_a?(Integer) })
        errors << "#{tag}: \"stats\" must be null or {athletes, clubs, spectators} with whole numbers"
      end
    end
    ids
  end

  def check_results(list, athletes, athlete_ids, event_ids, errors)
    return errors << 'results.json: must be an array' unless list.is_a?(Array)

    sex_of = athletes.to_h { |a| [a['id'], a['sex']] }
    seen = Hash.new(0)
    list.each_with_index do |r, i|
      tag = "results.json[#{i}] (#{r['athleteId']} @ #{r['eventId']})"
      errors << "#{tag}: eventId \"#{r['eventId']}\" not found in events.json" unless event_ids.include?(r['eventId'])
      errors << "#{tag}: athleteId \"#{r['athleteId']}\" not found in athletes.json" unless athlete_ids.include?(r['athleteId'])
      seen[[r['athleteId'], r['eventId'], r['event']]] += 1

      lifts = r.values_at('squat', 'bench', 'deadlift')
      (lifts + [r['total'], r['bodyweight']]).each do |v|
        errors << "#{tag}: lifts, total and bodyweight must be numbers or null" unless v.nil? || v.is_a?(Numeric)
      end
      if r['event'].to_s.upcase == 'SBD' && lifts.all? { |v| v.is_a?(Numeric) } && r['total'].is_a?(Numeric) &&
         (lifts.sum - r['total']).abs > 0.001
        errors << "#{tag}: total #{r['total']} != squat + bench + deadlift (#{lifts.sum})"
      end
      errors << "#{tag}: \"medal\" must be gold, silver, bronze or null" unless MEDALS.include?(r['medal'])
      errors << "#{tag}: \"trophies\" must be an array" unless r['trophies'].nil? || r['trophies'].is_a?(Array)

      wc = r['weightClass']
      sex = sex_of[r['athleteId']]
      next if wc.nil? || sex.nil?

      if !WEIGHT_CLASSES[sex].include?(wc)
        errors << "#{tag}: weightClass \"#{wc}\" is not an IPF class for sex #{sex} " \
                  "(valid: #{WEIGHT_CLASSES[sex].join(', ')})"
      elsif wc == YOUTH_ONLY[sex] && !r['division'].to_s.match?(YOUTH_DIVISION)
        errors << "#{tag}: weightClass \"#{wc}\" is only for sub-junior/junior, but division is #{r['division'].inspect}"
      end
    end
    seen.each { |k, n| errors << "results.json: duplicate result for #{k[0]} @ #{k[1]} (#{k[2]})" if n > 1 }
  end

  def check_simple_list(file, list, errors)
    return errors << "#{file}.json: must be an array" unless list.is_a?(Array)

    check_unique_ids("#{file}.json", list, errors)
  end

  def check_shop(list, errors)
    return errors << 'shop.json: must be an array' unless list.is_a?(Array)

    check_unique_ids('shop.json', list, errors)
    list.each do |s|
      tag = "\"#{s['id']}\""
      errors << "shop.json: #{tag}: \"status\" must be \"on-sale\" or \"past\"" unless %w[on-sale past].include?(s['status'])
      check_image('shop.json', tag, s['image'], errors)
    end
  end

  # gear.json: gear on the "Empieza" page, with EUR prices checked on the store pages.
  def check_gear(obj, errors)
    unless obj.is_a?(Hash) && obj['items'].is_a?(Array)
      return errors << 'gear.json: must be an object with an "items" array'
    end

    errors << 'gear.json: "checkedOn" must be a valid YYYY-MM-DD date' unless valid_date?(obj['checkedOn'])
    al = obj['ipfApprovedList']
    unless al.nil? || (al.is_a?(Hash) && al['name'].is_a?(String) && al['url'].is_a?(String) && al['url'].start_with?('https://'))
      errors << 'gear.json: "ipfApprovedList" must be null or {name, url (https)}'
    end
    check_unique_ids('gear.json', obj['items'], errors)
    obj['items'].each do |item|
      tag = "\"#{item['id']}\""
      %w[name what].each do |k|
        errors << "gear.json: #{tag}: \"#{k}\" must be a non-empty string" unless item[k].is_a?(String) && !item[k].strip.empty?
      end
      errors << "gear.json: #{tag}: \"section\" must be one of #{GEAR_SECTIONS.join(', ')}" unless GEAR_SECTIONS.include?(item['section'])
      next errors << "gear.json: #{tag}: \"options\" must be an array (empty = no product suggestions)" unless item['options'].is_a?(Array)

      item['options'].each_with_index do |o, i|
        otag = "#{tag} options[#{i}]"
        errors << "gear.json: #{otag}: \"tier\" must be omitted or one of #{GEAR_TIERS.join(', ')}" unless o['tier'].nil? || GEAR_TIERS.include?(o['tier'])
        errors << "gear.json: #{otag}: \"model\" must be a non-empty string" unless o['model'].is_a?(String) && !o['model'].strip.empty?
        errors << "gear.json: #{otag}: \"store\" must be omitted or a non-empty string" unless o['store'].nil? || (o['store'].is_a?(String) && !o['store'].strip.empty?)
        errors << "gear.json: #{otag}: \"price\" must be a number >= 0 or null" unless o['price'].nil? || (o['price'].is_a?(Numeric) && o['price'] >= 0)
        errors << "gear.json: #{otag}: \"url\" must be omitted or start with https://" unless o['url'].nil? || (o['url'].is_a?(String) && o['url'].start_with?('https://'))
        errors << "gear.json: #{otag}: \"ipfApproved\" must be omitted, true or false" unless o['ipfApproved'].nil? || bool?(o['ipfApproved'])
        next if o['photos'].nil?
        next errors << "gear.json: #{otag}: \"photos\" must be omitted or an array" unless o['photos'].is_a?(Array)

        o['photos'].each_with_index do |ph, j|
          ptag = "#{otag} photos[#{j}]"
          unless ph.is_a?(Hash) && ph['file'].is_a?(String) && ph['alt'].is_a?(String) && !ph['alt'].strip.empty?
            next errors << "gear.json: #{ptag}: must be {file, alt, credit (optional)} with a non-empty alt"
          end

          check_image('gear.json', ptag, ph['file'], errors)
          cr = ph['credit']
          next if cr.nil? || (cr.is_a?(Hash) && %w[author license url].all? { |k| cr[k].is_a?(String) && !cr[k].strip.empty? } && cr['url'].start_with?('https://'))

          errors << "gear.json: #{ptag}: \"credit\" must be omitted or {author, license, url (https)}"
        end
      end
    end
  end

  def check_sponsors(obj, errors)
    unless obj.is_a?(Hash) && obj['sponsors'].is_a?(Array) && obj['tiers'].is_a?(Array)
      return errors << 'sponsors.json: must be an object with "tiers" and "sponsors" arrays'
    end

    check_unique_ids('sponsors.json (tiers)', obj['tiers'], errors)
    check_unique_ids('sponsors.json (sponsors)', obj['sponsors'], errors)
    obj['sponsors'].each do |s|
      check_image('sponsors.json', "\"#{s['id']}\"", s['logo'], errors)
      errors << "sponsors.json: \"#{s['id']}\": \"visible\" must be true or false" unless bool?(s['visible'])
    end
  end
end

if $PROGRAM_NAME == __FILE__
  _data, errors = CheckData.run
  if errors.empty?
    puts 'Data OK: all checks passed.'
  else
    warn "Data check failed with #{errors.size} error(s):"
    errors.each { |e| warn "  - #{e}" }
    exit 1
  end
end
