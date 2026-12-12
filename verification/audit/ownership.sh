#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sed '/^endmodule/d' hw/rpm_core.v > "$tmp/proof.v"
cat >>"$tmp/proof.v" <<'VERILOG'
  // One arbitrary transition. No ISA, valid predecode, bus or schedule assumption.
  reg [3:0] old_loss, old_mask, old_oe, old_out;
  reg [1:0] old_role;
  reg old_reset, old_sup, old_contradiction;
  always @(posedge clk) begin
    old_role <= role;
    old_reset <= !rst_n || rst;
    old_loss <= demoted;
    old_mask <= role_mask;
    old_oe <= oe;
    old_out <= out;
    old_sup <= sup;
    old_contradiction <= exec_en && !halted && op==3 && !p_cf && sup &&
                         ((p_dbit ^ cinv) != p_bus);
  end
  always @* begin
    if (old_reset || !rst_n) begin
      assert(oe == 0 && demoted == 0);
    end else begin
      assert((old_loss & ~demoted) == 0);
      if (old_contradiction) assert(demoted[old_role] && oe == 0);
      if (old_loss != demoted) assert(oe == 0);
      if (!old_sup) begin
        assert((oe & ~old_oe) == 0);
        assert((oe & (out ^ old_out)) == 0);
      end
      // Induction step for a constant role assignment. At reset oe=0.
      if (old_mask == role_mask && (!(old_mask & ~old_loss) ? old_oe==0 : 1))
        if (!(role_mask & ~demoted)) assert(oe == 0);
    end
    if (demoted[role] || !role_mask[role]) assert(!sup);
  end
endmodule
VERILOG
run() {
  yosys -Q -p "read_verilog -formal $1; prep -top rpm_core; async2sync; opt; sat -seq 2 -prove-skip 1 -prove-asserts $2" >"$tmp/log"
  grep 'SAT proof' "$tmp/log"
}
run "$tmp/proof.v" -verify
# Check that proof obligations can actually detect re-enabling lost roles.
sed 's/ \& ~demoted\[role\]//' "$tmp/proof.v" > "$tmp/reacquire.v"
run "$tmp/reacquire.v" -falsify
sed "s/demoted\[role\] <= 1'b1;/demoted[role] <= 1'b0;/" "$tmp/proof.v" > "$tmp/noloss.v"
run "$tmp/noloss.v" -falsify
