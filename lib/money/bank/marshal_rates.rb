# frozen_string_literal: true

require "bigdecimal"

class Money
  module Bank
    # Serializer for the deprecated +:ruby+ rate format.
    #
    # +Marshal.load+ can execute arbitrary code when given untrusted data, and
    # its +proc+ argument runs too late to prevent it. This module never calls
    # it: +load+ reads the Marshal format itself and only understands what
    # exported rates consist of, a flat hash of strings to numbers (or numeric
    # strings, or +nil+). Anything else raises an +ArgumentError+, and no class named in
    # the data is ever looked up.
    #
    # @private
    module MarshalRates
      def self.dump(rates)
        Marshal.dump(rates)
      end

      def self.load(string)
        Reader.new(string).read
      end

      # @private
      class Reader
        VERSION = "\x04\x08".b.freeze
        ENCODINGS = { "T" => Encoding::UTF_8, "F" => Encoding::US_ASCII }.freeze

        def initialize(string)
          @data = string.b
          @position = 0
          @symbols = []
          # Marshal refers to repeated objects by their index, the hash being 0.
          @objects = [nil]
        end

        def read
          invalid! unless bytes(2) == VERSION

          type = bytes(1)
          invalid! unless ["{", "}"].include?(type)

          rates = Array.new(length) { [read_string, read_value] }.to_h
          # "}" is a hash with a default value, which follows the pairs and isn't needed.
          read_value if type == "}"
          rates
        end

        private

        def read_string
          value = read_value
          invalid! unless value.is_a?(String)
          value
        end

        # Doesn't use +read_value+, so that nested data can't cause deep recursion.
        def read_integer
          value =
            case bytes(1)
            when "i" then integer
            when "l" then register(bignum)
            when "@" then @objects[length]
            end
          invalid! unless value.is_a?(Integer)
          value
        end

        def read_value
          case bytes(1)
          when "0" then nil
          when "i" then integer
          when "l" then register(bignum)
          when "f" then register(float)
          when '"' then register(bytes(length))
          when "I" then with_encoding
          when "u" then register(big_decimal)
          when "U" then rational
          when "@" then @objects[length] || invalid!
          else invalid!
          end
        end

        def register(object)
          @objects << object
          object
        end

        def with_encoding
          case bytes(1)
          when '"'
            # Registered first, as the name of the encoding can take up an index too.
            string = register(bytes(length))
            string.force_encoding(encoding)
          when "u"
            number = big_decimal
            encoding
            register(number)
          else
            invalid!
          end
        end

        def encoding
          invalid! unless length == 1

          case symbol
          when "E" then ENCODINGS[bytes(1)] || invalid!
          when "encoding" then named_encoding
          else invalid!
          end
        end

        # The name is a plain string the first time, and a link to it afterwards.
        def named_encoding
          name =
            case bytes(1)
            when '"' then register(bytes(length))
            when "@" then @objects[length]
            end
          invalid! unless name.is_a?(String)
          Encoding.find(name) || invalid!
        end

        def big_decimal
          invalid! unless symbol == "BigDecimal"
          # Dumped as "<precision>:<number>"
          BigDecimal(bytes(length).split(":", 2).last.to_s)
        end

        def rational
          invalid! unless symbol == "Rational" && bytes(1) == "[" && length == 2

          # The number and the array of its parts both take up an index.
          index = @objects.size
          @objects.push(nil, nil)
          parts = [read_integer, read_integer]
          invalid! if parts.last.zero?
          @objects[index] = Rational(*parts)
        end

        def float
          case (value = bytes(length))
          when "nan" then Float::NAN
          when "inf" then Float::INFINITY
          when "-inf" then -Float::INFINITY
          else Float(value)
          end
        end

        def bignum
          sign = bytes(1)
          invalid! unless ["+", "-"].include?(sign)
          magnitude = little_endian(length * 2)
          sign == "-" ? -magnitude : magnitude
        end

        def symbol
          case bytes(1)
          when ":" then bytes(length).tap { |name| @symbols << name }
          when ";" then @symbols[length] || invalid!
          else invalid!
          end
        end

        def length
          value = integer
          invalid! if value.negative? || value > @data.bytesize
          value
        end

        # The first byte holds either a small number or the count of bytes that follow.
        def integer
          first = bytes(1).unpack1("c")
          case first
          when 0 then 0
          when 5..127 then first - 5
          when -128..-5 then first + 5
          when 1..4 then little_endian(first)
          else little_endian(-first) - (1 << (8 * -first))
          end
        end

        def little_endian(size)
          bytes(size).reverse.unpack1("H*").to_i(16)
        end

        def bytes(size)
          invalid! if @position + size > @data.bytesize
          chunk = @data.byteslice(@position, size)
          @position += size
          chunk
        end

        def invalid!
          raise ArgumentError, "invalid or unsupported data in :ruby rates, only strings, numbers and nil are allowed"
        end
      end

      private_constant :Reader
    end

    private_constant :MarshalRates
  end
end
