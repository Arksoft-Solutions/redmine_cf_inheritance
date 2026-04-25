# frozen_string_literal: true

require_relative '../test_helper'

# Fake CustomField class: responde a `.where(name: ...).first` y cuenta queries.
# Registrable con `.register(name, object)` para indicar qué records "existen".
class FakeCustomFieldClass
  class Relation
    def initialize(record)
      @record = record
    end

    def first
      @record
    end
  end

  class << self
    attr_accessor :stub_name, :records, :calls

    def reset!(stub_name)
      @stub_name = stub_name
      @records = {}
      @calls = 0
    end

    def register(name, record)
      @records[name] = record
    end

    def name
      @stub_name
    end

    def where(conditions)
      @calls += 1
      Relation.new(@records[conditions[:name]])
    end
  end
end

# Dos stubs distintos, cada uno con su propio state a nivel de clase.
class IssueCFStub < FakeCustomFieldClass; end
class TimeEntryCFStub < FakeCustomFieldClass; end

class ResolverTest < Minitest::Test
  def setup
    IssueCFStub.reset!('IssueCustomField')
    TimeEntryCFStub.reset!('TimeEntryCustomField')
    CfInheritance::Resolver.clear_cache!
  end

  # ---- happy path ------------------------------------------------------------

  def test_lookup_devuelve_el_record_encontrado
    cf = Object.new
    IssueCFStub.register('Perfil', cf)

    assert_same cf, CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
  end

  def test_lookup_devuelve_nil_si_no_hay_record
    assert_nil CfInheritance::Resolver.lookup('NoExiste', IssueCFStub)
  end

  # ---- cache behavior --------------------------------------------------------

  def test_segunda_lookup_usa_cache_y_no_requery
    IssueCFStub.register('Perfil', Object.new)

    CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
    CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
    CfInheritance::Resolver.lookup('Perfil', IssueCFStub)

    assert_equal 1, IssueCFStub.calls
  end

  def test_cachea_resultado_nil_y_no_requery
    CfInheritance::Resolver.lookup('NoExiste', IssueCFStub)
    CfInheritance::Resolver.lookup('NoExiste', IssueCFStub)

    assert_equal 1, IssueCFStub.calls
  end

  def test_clases_distintas_se_cachean_separadamente
    issue_cf = Object.new
    te_cf    = Object.new
    IssueCFStub.register('Perfil', issue_cf)
    TimeEntryCFStub.register('Perfil', te_cf)

    assert_same issue_cf, CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
    assert_same te_cf,    CfInheritance::Resolver.lookup('Perfil', TimeEntryCFStub)

    assert_equal 1, IssueCFStub.calls
    assert_equal 1, TimeEntryCFStub.calls
    assert_equal 2, CfInheritance::Resolver.cache_size
  end

  def test_clear_cache_fuerza_requery
    IssueCFStub.register('Perfil', Object.new)
    CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
    assert_equal 1, IssueCFStub.calls

    CfInheritance::Resolver.clear_cache!
    assert_equal 0, CfInheritance::Resolver.cache_size

    CfInheritance::Resolver.lookup('Perfil', IssueCFStub)
    assert_equal 2, IssueCFStub.calls
  end

  # ---- entradas inválidas ----------------------------------------------------

  def test_field_name_nil_devuelve_nil_sin_query
    assert_nil CfInheritance::Resolver.lookup(nil, IssueCFStub)
    assert_equal 0, IssueCFStub.calls
  end

  def test_field_name_vacio_devuelve_nil_sin_query
    assert_nil CfInheritance::Resolver.lookup('', IssueCFStub)
    assert_equal 0, IssueCFStub.calls
  end

  def test_field_name_whitespace_devuelve_nil_sin_query
    assert_nil CfInheritance::Resolver.lookup('   ', IssueCFStub)
    assert_equal 0, IssueCFStub.calls
  end

  def test_clase_nil_devuelve_nil_sin_error
    assert_nil CfInheritance::Resolver.lookup('Perfil', nil)
  end

  def test_field_name_symbol_funciona_igual
    cf = Object.new
    IssueCFStub.register('Perfil', cf)
    assert_same cf, CfInheritance::Resolver.lookup(:Perfil, IssueCFStub)
  end
end
