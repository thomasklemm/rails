# frozen_string_literal: true

module ActiveRecord
  module ConnectionAdapters
    module SQLite3
      module SchemaStatements # :nodoc:
        # Returns an array of indexes for the given table.
        def indexes(table_name)
          result = fetch_indexes(Array(table_name).map(&:to_s))
          table_name.is_a?(Array) ? result : result[table_name.to_s]
        end

        def add_foreign_key(from_table, to_table, if_not_exists: false, **options)
          options = foreign_key_options(from_table, to_table, options)
          return if if_not_exists && foreign_key_exists?(from_table, to_table, **options.slice(:column, :primary_key))

          assert_valid_deferrable(options[:deferrable])

          alter_table(from_table) do |definition|
            to_table = strip_table_name_prefix_and_suffix(to_table)
            definition.foreign_key(to_table, **options)
          end
        end

        def remove_foreign_key(from_table, to_table = nil, **options)
          to_table ||= options[:to_table]
          return if options.delete(:if_exists) && !foreign_key_exists?(from_table, to_table, **options.slice(:column, :name))

          options = options.except(:to_table, :validate)
          fkey = foreign_key_for!(from_table, to_table: to_table, **options)

          foreign_keys = foreign_keys(from_table)
          foreign_keys.delete(fkey)
          alter_table(from_table, foreign_keys)
        end

        def virtual_table_exists?(table_name)
          query_values(data_source_sql(table_name, type: "VIRTUAL TABLE")).any?
        end

        def check_constraints(table_name)
          result = fetch_check_constraints(Array(table_name).map(&:to_s))
          table_name.is_a?(Array) ? result : result[table_name.to_s]
        end

        def add_check_constraint(table_name, expression, if_not_exists: false, **options)
          return if if_not_exists && check_constraint_exists?(table_name, expression: expression, **options)

          alter_table(table_name) do |definition|
            definition.check_constraint(expression, **options)
          end
        end

        def remove_check_constraint(table_name, expression = nil, if_exists: false, **options)
          return if if_exists && !check_constraint_exists?(table_name, expression: expression, **options)

          check_constraints = check_constraints(table_name)
          chk_name_to_delete = check_constraint_for!(table_name, expression: expression, **options).name
          check_constraints.delete_if { |chk| chk.name == chk_name_to_delete }
          alter_table(table_name, foreign_keys(table_name), check_constraints)
        end

        def create_schema_dumper(options)
          SQLite3::SchemaDumper.create(self, options)
        end

        def schema_creation # :nodoc
          SQLite3::SchemaCreation.new(self)
        end

        private
          def read_tables(tables)
            return {} if tables.empty?

            rows = yield(resolved_tables(tables, ["temp", "main"])).group_by { |row| row["table_name"] }
            elsewhere = tables.reject { |table| rows[table]&.first&.fetch("database") }

            if elsewhere.any?
              databases = query_rows("PRAGMA database_list").map(&:second)
              rows.merge!(yield(resolved_tables(elsewhere, databases)).group_by { |row| row["table_name"] })
            end

            rows
          end

          def resolved_tables(tables, databases)
            masters = databases.map.with_index do |database, position|
              "SELECT #{position} AS position, #{quote(database)} AS database, name, type, sql FROM #{quote_column_name(database)}.sqlite_master"
            end

            <<~SQL
              WITH master AS (#{masters.join(" UNION ALL ")}),
              names (table_name) AS (VALUES #{tables.map { |table| "(#{quote(table)})" }.join(", ")}),
              tables AS (
                SELECT n.table_name, m.database, m.type, m.sql, min(m.position)
                FROM names n
                LEFT JOIN master m ON m.name = n.table_name COLLATE NOCASE AND m.type IN ('table', 'view')
                  AND (m.name = n.table_name OR m.name IN (SELECT name FROM pragma_table_list(n.table_name)))
                GROUP BY n.table_name
              )
            SQL
          end

          def database_for(table_name)
            databases = query_values("PRAGMA table_list(#{quote(table_name.to_s)})")
            databases.include?("temp") ? "temp" : databases.first
          end

          def attached_database_for(table_name)
            database = database_for(table_name)
            database unless ["temp", "main"].include?(database)
          end

          def fetch_indexes(tables)
            rows = read_tables(tables) do |resolved_tables|
              query_all(<<~SQL)
                #{resolved_tables}
                SELECT t.table_name, t.database, i.name, i."unique", m.sql, c.name AS column_name
                FROM tables t
                LEFT JOIN pragma_index_list(t.table_name) i ON i.name NOT GLOB 'sqlite_*'
                LEFT JOIN master m ON m.database = t.database AND m.type = 'index' AND m.name = i.name
                LEFT JOIN pragma_index_info(i.name, t.database) c
                ORDER BY t.table_name, i.seq, c.seqno
              SQL
            end

            tables.index_with do |table_name|
              indexes = rows.fetch(table_name, []).select { |row| row["name"] }.group_by { |row| row["name"] }

              indexes.each_value.map do |group|
                build_index(table_name, group.first, group.first["sql"], group.map { |row| row["column_name"] })
              end
            end
          end

          def build_index(table_name, row, index_sql, columns)
            /\bON\b\s*"?(\w+?)"?\s*\((?<expressions>.+?)\)(?:\s*WHERE\b\s*(?<where>.+?))?(?:\s*\/\*.*\*\/)?\s*\z/im =~ index_sql

            where = where.sub(/\s*\/\*.*\*\/\z/, "") if where
            orders = {}

            if columns.any?(&:nil?) # index created with an expression
              columns = expressions
            else
              # Add info on sort order for columns (only desc order is explicitly specified,
              # asc is the default)
              if index_sql # index_sql can be null in case of primary key indexes
                index_sql.scan(/"(\w+)" DESC/).flatten.each { |order_column|
                  orders[order_column] = :desc
                }
              end
            end

            IndexDefinition.new(
              table_name,
              row["name"],
              row["unique"] != 0,
              columns,
              where: where,
              orders: orders
            )
          end

          def fetch_check_constraints(tables)
            structures = table_structures(tables)

            tables.index_with do |table_name|
              create_table_sql, = structures[table_name]

              create_table_sql.to_s.scan(/CONSTRAINT\s+(?<name>\w+)\s+CHECK\s+\((?<expression>(:?[^()]|\(\g<expression>\))+)\)/i).map do |name, expression|
                CheckConstraintDefinition.new(table_name, expression, name: name)
              end
            end
          end

          def valid_table_definition_options
            super + [:rename]
          end

          def create_table_definition(name, **options)
            SQLite3::TableDefinition.new(self, name, **options)
          end

          def validate_index_length!(table_name, new_name, internal = false)
            super unless internal
          end

          #: (String, Hash[String, untyped], Array[Hash[String, untyped]], Integer) -> ActiveRecord::ConnectionAdapters::SQLite3::Column
          def new_column_from_field(table_name, field, definitions, slot)
            default = field["dflt_value"]

            type_metadata = fetch_type_metadata(field["type"])
            default_value = extract_value_from_default(default)
            generated_type = extract_generated_type(field)

            if generated_type.present?
              default_function = default
            else
              default_function = extract_default_function(default_value, default)
            end

            rowid = is_column_the_rowid?(field, definitions)

            Column.new(
              field["name"],
              lookup_cast_type(field["type"]),
              default_value,
              type_metadata,
              field["notnull"].to_i == 0,
              default_function,
              collation: field["collation"],
              auto_increment: field["auto_increment"],
              rowid: rowid,
              generated_type: generated_type,
              slot: slot
            )
          end

          INTEGER_REGEX = /integer/i
          # if a rowid table has a primary key that consists of a single column
          # and the declared type of that column is "INTEGER" in any mixture of upper and lower case,
          # then the column becomes an alias for the rowid.
          def is_column_the_rowid?(field, column_definitions)
            return false unless INTEGER_REGEX.match?(field["type"]) && field["pk"] == 1
            # is the primary key a single column?
            column_definitions.one? { |c| c["pk"] > 0 }
          end

          def data_source_sql(name = nil, type: nil)
            scope = quoted_scope(name, type: type)
            scope[:type] ||= "'table','view'"

            sql = +"SELECT name FROM pragma_table_list WHERE schema <> 'temp'"
            sql << " AND name NOT IN ('sqlite_sequence', 'sqlite_schema')"
            sql << " AND name = #{scope[:name]}" if scope[:name]
            sql << " AND type IN (#{scope[:type]})"
            sql
          end

          def quoted_scope(name = nil, type: nil)
            type = \
              case type
              when "BASE TABLE"
                "'table'"
              when "VIEW"
                "'view'"
              when "VIRTUAL TABLE"
                "'virtual'"
              end
            scope = {}
            scope[:name] = quote(name) if name
            scope[:type] = type if type
            scope
          end

          def assert_valid_deferrable(deferrable)
            return if !deferrable || %i(immediate deferred).include?(deferrable)

            raise ArgumentError, "deferrable must be `:immediate` or `:deferred`, got: `#{deferrable.inspect}`"
          end

          def extract_generated_type(field)
            case field["hidden"]
            when 2 then :virtual
            when 3 then :stored
            end
          end
      end
    end
  end
end
