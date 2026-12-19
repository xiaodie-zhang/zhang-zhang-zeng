module RacePulseFinal

abstract sig Role {}
one sig EnthusiastRole, DeveloperRole extends Role {}
abstract sig DataType {}
one sig Telemetry, Location, LapTiming, Standing, PitStop, Weather, RaceControlEvent extends DataType {}
abstract sig SubscriptionState {}
one sig Active, Paused, Cancelled extends SubscriptionState {}

sig Session { var isLive: one Int }
sig Driver {}
sig Consumer { role: one Role, var delivered: set DataPacket }
var sig RegisteredConsumer, DeletedConsumer in Consumer {}
sig FilterRule { targetSession: lone Session, drivers: set Driver, dataTypes: some DataType }
sig Subscription { owner: one Consumer, filter: one FilterRule, var status: lone SubscriptionState }
var sig CreatedSubscription in Subscription {}
var sig VisibleFilter in FilterRule {}
sig Credential { owner: one Consumer }
var sig ValidCredential in Credential {}
sig DataPacket { packetId: one Int, session: one Session, driver: lone Driver, dtype: one DataType, isCritical: one Int }
var sig IngestedPacket in DataPacket {}
sig HistoricalRecord { packet: one DataPacket }
var sig Stored in HistoricalRecord {}
sig BackpressureQueue { var queuedPackets: set DataPacket }

fact DomainRules {
  all p: DataPacket | p.isCritical in 0 + 1
  all p: DataPacket | p.isCritical = 1 implies p.dtype = RaceControlEvent
  all disj p,q: DataPacket | p.packetId != q.packetId
  all disj r,t: HistoricalRecord | r.packet != t.packet
  all cr: Credential | cr.owner.role = DeveloperRole
  always {
    no RegisteredConsumer & DeletedConsumer
    all s: Session | s.isLive in 0 + 1
    VisibleFilter = CreatedSubscription.filter
    ValidCredential.owner in RegisteredConsumer
    Stored.packet in IngestedPacket
    all q: BackpressureQueue | q.queuedPackets in IngestedPacket
    all sub: Subscription | {
      (sub in CreatedSubscription) iff (one sub.status)
      sub in CreatedSubscription implies sub.owner in RegisteredConsumer + DeletedConsumer
      sub.owner in DeletedConsumer and sub in CreatedSubscription implies sub.status = Cancelled
    }
  }
}

fact Lifecycle {
  always {
    DeletedConsumer in DeletedConsumer'
    RegisteredConsumer in RegisteredConsumer' + DeletedConsumer'
    DeletedConsumer' - DeletedConsumer in RegisteredConsumer
    CreatedSubscription in CreatedSubscription'
    IngestedPacket in IngestedPacket'
    Stored in Stored'
    all sub: Subscription | {
      sub.status = Active implies sub.status' in Active + Paused + Cancelled
      sub.status = Paused implies sub.status' in Paused + Active + Cancelled
      sub.status = Cancelled implies sub.status' = Cancelled
      no sub.status implies (no sub.status' or sub.status' = Active)
    }
  }
}

pred matchesFilter[f: FilterRule, p: DataPacket] {
  no f.targetSession or f.targetSession = p.session
  p.dtype in f.dataTypes
  no f.drivers or p.driver in f.drivers and some p.driver
}
pred canReceiveLive[c: Consumer, p: DataPacket] {
  c in RegisteredConsumer
  p in IngestedPacket
  p.session.isLive = 1
  some sub: CreatedSubscription | sub.owner = c and sub.status = Active and matchesFilter[sub.filter,p]
}
fact DeliveryPolicy {
  always (all c: Consumer, p: c.delivered | canReceiveLive[c,p])
}

assert NoUnrequestedDataDelivery {
  always (all c: Consumer, p: c.delivered | some sub: CreatedSubscription | sub.owner = c and sub.status = Active and matchesFilter[sub.filter,p])
}
assert DeletedAccountReceivesNoLiveFeed {
  always (all c: DeletedConsumer | no c.delivered)
}
assert PausedOrCancelledSubBlocksDelivery {
  always (all c: Consumer | (no sub: CreatedSubscription | sub.owner = c and sub.status = Active) implies no c.delivered)
}
assert CriticalAlertsProperlyRouted {
  always (all c: Consumer, p: c.delivered | p.isCritical = 1 implies (p.dtype = RaceControlEvent and canReceiveLive[c,p]))
}
assert AccountDeletionPreservesHistory {
  always (some (DeletedConsumer' - DeletedConsumer) implies Stored in Stored')
}

// Static identities are bound once, then reused in every state.
pred RacePulseLifecycleScenario {
  some disj fan, dev: Consumer, disj sf, sd: Subscription,
       disj normal, urgent: DataPacket, rec: HistoricalRecord, cr: Credential | {
    fan.role = EnthusiastRole
    dev.role = DeveloperRole
    sf.owner = fan
    sd.owner = dev
    sf.filter != sd.filter
    cr.owner = dev
    normal.dtype = Telemetry
    normal.isCritical = 0
    urgent.dtype = RaceControlEvent
    urgent.isCritical = 1
    normal.session = urgent.session
    rec.packet = normal
    matchesFilter[sf.filter,normal]
    matchesFilter[sd.filter,normal]
    matchesFilter[sf.filter,urgent]
    matchesFilter[sd.filter,urgent]
    always normal.session.isLive = 1

    // State 0: no registered consumers or created business objects.
    no RegisteredConsumer
    no DeletedConsumer
    no ValidCredential
    no CreatedSubscription
    no IngestedPacket
    no Stored
    no delivered

    after {
      // State 1: registration and credential issuance.
      RegisteredConsumer = fan + dev
      no DeletedConsumer
      ValidCredential = cr
      no CreatedSubscription
      no IngestedPacket
      no Stored
      no delivered
      after {
        // State 2: subscription activation and telemetry persistence.
        RegisteredConsumer = fan + dev
        no DeletedConsumer
        ValidCredential = cr
        CreatedSubscription = sf + sd
        sf.status = Active
        sd.status = Active
        IngestedPacket = normal
        Stored = rec
        fan.delivered = normal
        dev.delivered = normal
        after {
          // State 3: critical event delivery.
          RegisteredConsumer = fan + dev
          no DeletedConsumer
          ValidCredential = cr
          CreatedSubscription = sf + sd
          sf.status = Active
          sd.status = Active
          IngestedPacket = normal + urgent
          Stored = rec
          fan.delivered = urgent
          dev.delivered = urgent
          after {
            // State 4: developer pauses subscription.
            RegisteredConsumer = fan + dev
            no DeletedConsumer
            ValidCredential = cr
            CreatedSubscription = sf + sd
            sf.status = Active
            sd.status = Paused
            IngestedPacket = normal + urgent
            Stored = rec
            fan.delivered = normal
            no dev.delivered
            after {
              // State 5 and thereafter: account deletion and retention.
              always {
                RegisteredConsumer = fan
                DeletedConsumer = dev
                no ValidCredential
                CreatedSubscription = sf + sd
                sf.status = Active
                sd.status = Cancelled
                IngestedPacket = normal + urgent
                Stored = rec
                no delivered
              }
            }
          }
        }
      }
    }
  }
}

run RacePulseLifecycleScenario for 7 but 6..6 steps,
  exactly 2 Consumer, exactly 2 Subscription, exactly 2 FilterRule,
  exactly 1 Credential, exactly 1 Session, exactly 1 Driver,
  exactly 2 DataPacket, exactly 1 HistoricalRecord, exactly 0 BackpressureQueue

check NoUnrequestedDataDelivery for 4 but 7 DataType, 5 steps
check DeletedAccountReceivesNoLiveFeed for 4 but 7 DataType, 5 steps
check PausedOrCancelledSubBlocksDelivery for 4 but 7 DataType, 5 steps
check CriticalAlertsProperlyRouted for 4 but 7 DataType, 5 steps
check AccountDeletionPreservesHistory for 4 but 7 DataType, 5 steps
