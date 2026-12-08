import {ReservesUpdated} from "../generated/ProofOfReserve/ProofOfReserve";
import {ReserveSnapshot} from "../generated/schema";

export function handleReservesUpdated(event: ReservesUpdated): void {
    let snap = new ReserveSnapshot(event.params.roundId.toString());
    snap.answer = event.params.answer;
    snap.updatedAt = event.params.updatedAt;
    snap.save();
}
