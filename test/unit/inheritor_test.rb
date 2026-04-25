# frozen_string_literal: true

require_relative '../test_helper'

# Fakes para target y custom_field_values. Reutilizamos el enfoque del walker
# pero con los hooks necesarios para Inheritor (new_record?, custom_field_values).

class InheritorFakeCF
  attr_accessor :id, :name
  def initialize(id:, name:)
    @id = id
    @name = name
  end
end

class InheritorFakeCFV
  attr_accessor :custom_field_id, :custom_field, :value
  def initialize(custom_field_id:, custom_field:, value: nil)
    @custom_field_id = custom_field_id
    @custom_field = custom_field
    @value = value
  end
end

class InheritorFakeIssue
  class << self
    def name; 'Issue'; end
  end
  attr_accessor :id, :parent, :project, :new_record, :cfvs, :cf_values
  def initialize(id: 1, parent: nil, project: nil, new_record: true, cfvs: [], cf_values: {})
    @id = id
    @parent = parent
    @project = project
    @new_record = new_record
    @cfvs = cfvs
    @cf_values = cf_values
  end

  def new_record?; @new_record; end
  def custom_field_values; @cfvs; end
  def custom_field_value(cf_id); @cf_values[cf_id]; end
  def available_custom_fields
    @cf_values.keys.map { |id| InheritorFakeCF.new(id: id, name: "cf#{id}") }
  end
end

class InheritorFakeTimeEntry
  class << self
    def name; 'TimeEntry'; end
  end
  attr_accessor :id, :issue, :project, :new_record, :cfvs
  def initialize(id: 1, issue: nil, project: nil, new_record: true, cfvs: [])
    @id = id
    @issue = issue
    @project = project
    @new_record = new_record
    @cfvs = cfvs
  end

  def new_record?; @new_record; end
  def custom_field_values; @cfvs; end
end

class InheritorTest < Minitest::Test
  def setup
    IssueCustomField.reset!
    TimeEntryCustomField.reset!
    ProjectCustomField.reset!
    CfInheritance::Resolver.clear_cache!
    CfInheritance::Config.reset_for_tests!

    @issue_cf = InheritorFakeCF.new(id: 101, name: 'Perfil')
    @te_cf    = InheritorFakeCF.new(id: 201, name: 'Perfil')
    IssueCustomField.register('Perfil', @issue_cf)
    TimeEntryCustomField.register('Perfil', @te_cf)
  end

  def chain(overrides = {})
    CfInheritance::Chain.build(
      { field_name: 'Perfil', chain: %w[TimeEntry Issue] }.merge(overrides)
    )
  end

  # Target con CFV de Perfil + issue con valor 'Arq' en Perfil.
  def standard_te(value: nil, new_record: true)
    issue = InheritorFakeIssue.new(id: 42, cf_values: { 101 => 'Arq' })
    cfv = InheritorFakeCFV.new(custom_field_id: 201, custom_field: @te_cf, value: value)
    InheritorFakeTimeEntry.new(issue: issue, cfvs: [cfv], new_record: new_record)
  end

  def cfv_of(te)
    te.custom_field_values.first
  end

  # ---- happy path + respeto del valor manual --------------------------------

  def test_copia_valor_cuando_cfv_esta_vacio
    te = standard_te(value: nil)
    CfInheritance::Inheritor.apply(te, chain)
    assert_equal 'Arq', cfv_of(te).value
  end

  def test_respeta_valor_manual_si_overwrite_false
    te = standard_te(value: 'Manual')
    CfInheritance::Inheritor.apply(te, chain(overwrite: false))
    assert_equal 'Manual', cfv_of(te).value
  end

  def test_overwrite_true_pisa_valor_manual
    te = standard_te(value: 'Manual')
    CfInheritance::Inheritor.apply(te, chain(overwrite: true))
    assert_equal 'Arq', cfv_of(te).value
  end

  def test_no_hace_nada_si_source_walker_no_encuentra_valor
    issue = InheritorFakeIssue.new(cf_values: {}) # sin Perfil
    cfv = InheritorFakeCFV.new(custom_field_id: 201, custom_field: @te_cf, value: nil)
    te = InheritorFakeTimeEntry.new(issue: issue, cfvs: [cfv])

    CfInheritance::Inheritor.apply(te, chain)
    assert_nil cfv.value
  end

  # ---- only_on_create --------------------------------------------------------

  def test_only_on_create_true_salta_cuando_no_es_nuevo
    te = standard_te(value: nil, new_record: false)
    CfInheritance::Inheritor.apply(te, chain(only_on_create: true))
    assert_nil cfv_of(te).value
  end

  def test_only_on_create_true_aplica_cuando_es_nuevo
    te = standard_te(value: nil, new_record: true)
    CfInheritance::Inheritor.apply(te, chain(only_on_create: true))
    assert_equal 'Arq', cfv_of(te).value
  end

  def test_only_on_create_false_default_aplica_siempre
    te = standard_te(value: nil, new_record: false)
    CfInheritance::Inheritor.apply(te, chain)
    assert_equal 'Arq', cfv_of(te).value
  end

  # ---- skip silencioso cuando target no tiene el CF asignado ----------------

  def test_target_sin_cfv_del_field_no_rompe
    issue = InheritorFakeIssue.new(cf_values: { 101 => 'Arq' })
    te = InheritorFakeTimeEntry.new(issue: issue, cfvs: []) # sin CFV

    # No debe lanzar ni modificar nada.
    CfInheritance::Inheritor.apply(te, chain)
    assert_equal [], te.custom_field_values
  end

  def test_target_no_responde_custom_field_values_no_rompe
    target = Object.new
    # Sin custom_field_values, Inheritor hace early return silencioso en find_cfv.
    CfInheritance::Inheritor.apply(target, chain)
    # si llegamos hasta acá sin raise, OK
  end

  # ---- rescue de excepciones -------------------------------------------------

  def test_rescue_absorbe_excepcion_del_walker
    issue_explota = InheritorFakeIssue.new
    issue_explota.define_singleton_method(:custom_field_value) { |_id| raise 'boom!' }
    cfv = InheritorFakeCFV.new(custom_field_id: 201, custom_field: @te_cf, value: nil)
    te = InheritorFakeTimeEntry.new(issue: issue_explota, cfvs: [cfv])

    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      result = CfInheritance::Inheritor.apply(te, chain)
      assert_nil result
      assert_match(/ERROR/, log_io.string)
      assert_match(/boom!/, log_io.string)
    end
  end

  def test_rescue_absorbe_excepcion_al_asignar_cfv
    te = standard_te(value: nil)
    cfv = cfv_of(te)
    cfv.define_singleton_method(:value=) { |_| raise 'no asigno' }

    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      assert_nil CfInheritance::Inheritor.apply(te, chain)
      assert_match(/ERROR/, log_io.string)
    end
  end

  # ---- field_id override ----------------------------------------------------

  def test_field_id_en_chain_encuentra_cfv_por_id
    # field_id sirve para anclar el CFV del TARGET (lo consume Inheritor#find_cfv).
    # El lookup de las fuentes, en cambio, sigue siendo por nombre — por eso
    # el issue fuente expone 'Perfil' via IssueCustomField registrado en setup,
    # y el walker lo encuentra por name 'Perfil' aunque el id numérico (101)
    # no coincida con el field_id del chain (201).
    issue = InheritorFakeIssue.new(cf_values: { 101 => 'Arq' })
    cfv = InheritorFakeCFV.new(custom_field_id: 201, custom_field: @te_cf, value: nil)
    te = InheritorFakeTimeEntry.new(issue: issue, cfvs: [cfv])

    c = chain(field_id: 201)
    CfInheritance::Inheritor.apply(te, c)
    assert_equal 'Arq', cfv.value
  end

  def test_field_id_inexistente_no_encuentra_cfv_y_skip
    issue = InheritorFakeIssue.new(cf_values: { 101 => 'Arq' })
    cfv = InheritorFakeCFV.new(custom_field_id: 201, custom_field: @te_cf, value: nil)
    te = InheritorFakeTimeEntry.new(issue: issue, cfvs: [cfv])

    c = chain(field_id: 999)
    CfInheritance::Inheritor.apply(te, c)
    assert_nil cfv.value
  end

  # ---- apply_all -------------------------------------------------------------

  def test_apply_all_itera_chains_aplicables
    # Config devuelve 2 chains: una para TimeEntry (aplica) y otra para Issue (no).
    CfInheritance::Config.ui_source_override = {
      'chains' => [
        { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] },
        { 'field_name' => 'Otro',   'chain' => %w[Issue Project] }
      ]
    }

    te = standard_te(value: nil)
    CfInheritance::Inheritor.apply_all(te)
    assert_equal 'Arq', cfv_of(te).value
  end

  def test_apply_all_no_aborta_si_una_chain_falla
    CfInheritance::Config.ui_source_override = {
      'chains' => [
        { 'field_name' => 'Perfil', 'chain' => %w[TimeEntry Issue] }
      ]
    }

    te = standard_te(value: nil)
    # Rompemos la escritura: cualquier apply levanta → apply_all sigue.
    cfv_of(te).define_singleton_method(:value=) { |_| raise 'no' }

    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      CfInheritance::Inheritor.apply_all(te)
      assert_match(/ERROR/, log_io.string)
    end
  end

  # ---- logging --------------------------------------------------------------

  def test_log_info_en_copia_exitosa
    te = standard_te(value: nil)
    log_io = StringIO.new
    with_logger(Logger.new(log_io)) do
      CfInheritance::Inheritor.apply(te, chain)
      assert_match(/INFO/, log_io.string)
      assert_match(/copiado/, log_io.string)
      assert_match(/Perfil/, log_io.string)
    end
  end

  def test_log_debug_cuando_cfv_ya_tiene_valor
    te = standard_te(value: 'Manual')
    log_io = StringIO.new
    with_logger(Logger.new(log_io, level: Logger::DEBUG)) do
      CfInheritance::Inheritor.apply(te, chain)
      assert_match(/DEBUG/, log_io.string)
      assert_match(/ya tiene valor/, log_io.string)
    end
  end

  private

  def with_logger(logger)
    old = Rails.logger
    Rails.logger = logger
    CfInheritance.instance_variable_set(:@logger, nil)
    yield
  ensure
    Rails.logger = old
    CfInheritance.instance_variable_set(:@logger, nil)
  end
end
