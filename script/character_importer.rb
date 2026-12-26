require "csv"

class CharacterHierarchyImporter
  TAG_CLASSES = {
    character: Character,
    alpha: AlphaCharacter,
    beta: BetaCharacter,
    omega: OmegaCharacter
  }.freeze

  def initialize(path, apply: false)
    @path = path
    @apply = apply
    @errors = []
    @created = 0
    @reused = 0
    @associations = 0
  end

  def run
    rows = CSV.read(@path, headers: true)

    unless rows.headers.map(&:to_s).include?("fandom") &&
           rows.headers.map(&:to_s).include?("character")
      raise "CSV must contain fandom and character columns."
    end

    rows.each_with_index do |row, index|
      fandom_name = row["fandom"].to_s.strip
      character_name = row["character"].to_s.strip

      if fandom_name.empty? || character_name.empty?
        @errors << "Row #{index + 2}: fandom or character is blank."
        next
      end

      process_row(fandom_name, character_name, index + 2)
    end

    puts
    puts "----------------------------------------"
    puts(@apply ? "IMPORT COMPLETE" : "DRY RUN COMPLETE")
    puts "----------------------------------------"
    puts "Tags created: #{@created}"
    puts "Existing tags reused: #{@reused}"
    puts "Associations created: #{@associations}"
    puts "Errors: #{@errors.length}"

    @errors.each { |error| puts "ERROR: #{error}" }

    puts
    puts "No database changes were made." unless @apply
  end

  private

  def find_or_prepare_tag(klass, name, row_number)
    existing = Tag.find_by(name: name)

    if existing
      unless existing.class == klass
        @errors << "Row #{row_number}: '#{name}' already exists as #{existing.type}, not #{klass.name}."
        return nil
      end

      unless existing.canonical?
        @errors << "Row #{row_number}: '#{name}' exists but is not canonical."
        return nil
      end

      @reused += 1
      return existing
    end

    if @apply
      @created += 1
      klass.create!(name: name, canonical: true)
    else
      @created += 1
      nil
    end
  end

  def process_row(fandom_name, character_name, row_number)
    fandom = Tag.find_by(name: fandom_name)

    unless fandom.is_a?(Fandom) && fandom.canonical?
      @errors << "Row #{row_number}: fandom '#{fandom_name}' does not exist as a canonical Fandom tag."
      return
    end

    names = {
      character: character_name,
      alpha: "Alpha #{character_name}",
      beta: "Beta #{character_name}",
      omega: "Omega #{character_name}"
    }

    tags = {}

    names.each do |key, name|
      klass = TAG_CLASSES.fetch(key)
      tag = find_or_prepare_tag(klass, name, row_number)

      # In dry-run mode, nil means the tag would be created.
      if @apply && tag.nil?
        return
      end

      tags[key] = tag
    end

    unless @apply
      puts "Would process: #{fandom_name} / #{character_name}"
      puts "  Create or reuse: #{names.values.join(', ')}"
      puts "  Create or reuse 7 hierarchy associations"
      return
    end

    ActiveRecord::Base.transaction do
      character = tags.fetch(:character)
      alpha = tags.fetch(:alpha)
      beta = tags.fetch(:beta)
      omega = tags.fetch(:omega)

      associations = [
        [fandom, character],
        [fandom, alpha],
        [fandom, beta],
        [fandom, omega],
        [character, alpha],
        [character, beta],
        [character, omega]
      ]

      associations.each do |parent, child|
        association = parent.build_association(child)

        unless association.save
          raise ActiveRecord::Rollback,
                "Could not associate '#{child.name}' with '#{parent.name}': #{association.errors.full_messages.join(', ')}"
        end

        @associations += 1 if association.previously_new_record?
      end
    end

    puts "Imported: #{fandom_name} / #{character_name}"
  rescue StandardError => e
    @errors << "Row #{row_number}: #{e.class}: #{e.message}"
  end
end

path = ARGV[0] || "import/character_hierarchy.csv"
apply = ENV["APPLY"] == "YES"

CharacterHierarchyImporter.new(path, apply: apply).run
