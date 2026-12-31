/// Pending (all systems): the models of a unit take their step nearest to the goal first, and a chain of distances less than 0.0001 square
/// inches apart is one tie, by index (`mv::flow::flow_order`). Below 267 only two so close are a tie, which gives a chain no order.
pub const PENDING_EPOCH_WHOLE_ORDER: u32 = 267;
