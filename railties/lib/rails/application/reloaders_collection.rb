# frozen_string_literal: true

module Rails
  class Application < Engine
    # Wraps the application's set of file reloaders. When a reloader is removed
    # from the collection (via `clear` or `delete`), its `deactivate` method is
    # called so it can clean up external state such as registered callbacks.
    class ReloadersCollection < Array # :nodoc:
      def clear
        each { |r| r.deactivate if r.respond_to?(:deactivate) }
        super
      end

      def delete(reloader)
        reloader.deactivate if reloader.respond_to?(:deactivate)
        super
      end
    end
  end
end
