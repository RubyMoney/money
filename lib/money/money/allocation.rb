# frozen_string_literal: true

class Money
  class Allocation
    # Allocates a specified amount into parts based on their proportions or distributes
    # it evenly when the number of parts is specified numerically.
    #
    # The total of the allocated amounts will always equal the original amount.
    #
    # The parts can be specified as:
    #   Numeric — performs the split between a given number of parties evenly
    #   Array<Numeric> — allocates the amounts proportionally to the given array
    #
    # @param amount [Numeric] The total amount to be allocated.
    # @param parts [Numeric, Array<Numeric>] Number of parts to split into or an array (proportions for allocation)
    # @param decimal_cutoff [Boolean, Integer] Controls per-split precision:
    #   - When true, splits are truncated to whole amounts.
    #   - When an Integer N, splits are rounded to N decimal places.
    #   - When false or nil, no rounding/truncation is applied.
    #   Defaults to true (whole amounts).
    #
    # @return [Array<Numeric>] An array containing the allocated amounts.
    # @raise [ArgumentError] If parts is empty, or a proportion is negative
    #   or not finite. A negative proportion has no meaning as a share of
    #   the amount, and used to break the guarantee above: allocating 100
    #   by [-1, 2] returned [0, 200], and by [Float::NAN, 1] returned
    #   [0, 0], silently losing the whole amount.
    def self.generate(amount, parts, decimal_cutoff = true)
      parts =
        if parts.is_a?(Numeric)
          Array.new(parts, 1)
        else
          invalid = parts.any? do |part|
            !part.is_a?(Numeric) || part.negative? || (part.respond_to?(:finite?) && !part.finite?)
          end
          raise ArgumentError, "parts must be non-negative finite numbers" if invalid

          parts.all?(&:zero?) ? Array.new(parts.count, 1) : parts.dup
        end

      raise ArgumentError, "need at least one part" if parts.empty?

      if [amount, *parts].any? { |i| i.is_a?(BigDecimal) || i.is_a?(Float) || i.is_a?(Rational) }
        amount = convert_to_big_decimal(amount)
        parts.map! { |p| convert_to_big_decimal(p) }
      end

      result = []
      remaining_amount = amount

      parts_sum = parts.sum

      until parts.empty?
        part = parts.pop

        current_split = 0
        if parts_sum > 0
          current_split = split_part(remaining_amount, part, parts_sum, decimal_cutoff)
        end

        result.unshift current_split
        remaining_amount -= current_split
        parts_sum -= part
      end

      result
    end

    # Computes a single part of the allocation.
    #
    # The exact quotient is computed first (so it is never prematurely floored for
    # integer inputs) and then truncated towards zero or rounded, matching the
    # documented behaviour where left-over goes to the parts listed first for both
    # positive and negative amounts.
    def self.split_part(remaining_amount, part, parts_sum, decimal_cutoff)
      if decimal_cutoff.is_a?(TrueClass)
        (remaining_amount * part).quo(parts_sum).truncate
      elsif decimal_cutoff.is_a?(Integer)
        (remaining_amount * part).quo(parts_sum).round(decimal_cutoff)
      else
        remaining_amount * part / parts_sum
      end
    end
    private_class_method :split_part

    # Converts a given number to BigDecimal.
    # This method supports inputs of BigDecimal, Rational, and other numeric types by ensuring they are all returned
    # as BigDecimal instances for consistent handling.
    #
    # @param number [Numeric, BigDecimal, Rational] The number to convert.
    # @return [BigDecimal] The converted number as a BigDecimal.
    def self.convert_to_big_decimal(number)
      if number.is_a? BigDecimal
        number
      elsif number.is_a? Rational
        number.to_d(Money.conversion_precision)
      else
        BigDecimal(number.to_s)
      end
    end
  end
end
