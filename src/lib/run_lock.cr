module SliceDistributor
  # Per-run_id lock registry that serializes distribution for one run
  # and removes lock objects when the last waiter leaves.
  class RunLock
    getter mutex : Mutex
    property uses : Int32

    @@locks = Hash(String, RunLock).new
    @@locks_mu = Mutex.new

    def initialize
      @mutex = Mutex.new
      @uses = 0
    end

    def self.with_run_lock(run_id : String, &)
      lock = @@locks_mu.synchronize do
        entry = @@locks[run_id] ||= RunLock.new
        entry.uses += 1
        entry
      end

      begin
        lock.mutex.synchronize { yield }
      ensure
        @@locks_mu.synchronize do
          lock.uses -= 1
          if lock.uses <= 0
            @@locks.delete(run_id)
          end
        end
      end
    end

    # for spec
    def self.active_count : Int32
      @@locks_mu.synchronize { @@locks.size }
    end
  end
end
