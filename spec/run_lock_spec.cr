require "./spec_helper"

describe SliceDistributor::RunLock do
  describe ".with_run_lock" do
    it "serializes concurrent fibers for the same run_id" do
      order = [] of Int32
      ch_entered = Channel(Nil).new
      ch_release = Channel(Nil).new
      ch_done = Channel(Nil).new

      spawn do
        SliceDistributor::RunLock.with_run_lock("lock-serial") do
          order << 1
          ch_entered.send(nil)
          ch_release.receive
          order << 2
        end
      end

      ch_entered.receive
      spawn do
        SliceDistributor::RunLock.with_run_lock("lock-serial") do
          order << 3
        end
        ch_done.send(nil)
      end
      ch_release.send(nil)
      ch_done.receive

      order.should eq([1, 2, 3])
    end

    it "allows concurrent execution for different run_ids" do
      ch_entered = Channel(Nil).new
      ch_release = Channel(Nil).new

      spawn do
        SliceDistributor::RunLock.with_run_lock("lock-a") do
          ch_entered.send(nil)
          ch_release.receive
        end
      end

      ch_entered.receive
      entered_b = false
      SliceDistributor::RunLock.with_run_lock("lock-b") do
        entered_b = true
        ch_release.send(nil)
      end

      entered_b.should be_true
    end

    it "cleans up lock entry after last waiter leaves" do
      SliceDistributor::RunLock.with_run_lock("lock-cleanup") do
        SliceDistributor::RunLock.active_count.should be >= 1
      end

      SliceDistributor::RunLock.active_count.should eq(0)
    end

    it "cleans up after concurrent waiters" do
      ch_entered = Channel(Nil).new
      ch_release = Channel(Nil).new
      ch_first_done = Channel(Nil).new
      ch_second_done = Channel(Nil).new

      spawn do
        SliceDistributor::RunLock.with_run_lock("lock-waiters") do
          ch_entered.send(nil)
          ch_release.receive
        end
        ch_first_done.send(nil)
      end

      ch_entered.receive
      spawn do
        SliceDistributor::RunLock.with_run_lock("lock-waiters") { }
        ch_second_done.send(nil)
      end
      ch_release.send(nil)
      ch_first_done.receive
      ch_second_done.receive

      SliceDistributor::RunLock.active_count.should eq(0)
    end

    it "cleans up lock entry when block raises" do
      expect_raises(Exception, "boom") do
        SliceDistributor::RunLock.with_run_lock("lock-raise") do
          raise "boom"
        end
      end

      SliceDistributor::RunLock.active_count.should eq(0)
    end
  end
end
