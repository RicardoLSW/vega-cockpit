//! Test-only official mock for game_link_test.py. No fixed ports, real data or game calls.
use sc_telemetry_mock::MockServer;
use sc_telemetry_proto::v1::*;
use std::{
    io::{self, BufRead, Write},
    time::Duration,
};

fn observation(sequence: u64) -> TelemetryStreamResponse {
    TelemetryStreamResponse {
        header: Some(FrameHeader {
            sequence,
            game_time_unix_ms: 1_800_000_000_000 + 50 * sequence as i64,
        }),
        game: Some(GameFrame {
            state: 3,
            ..Default::default()
        }),
        actor: Some(ActorFrame {
            state: Some(ActorState {
                locomotion: 3,
                crew_role: 1,
                seat_name: "Pilot".into(),
                player_name: "VEGA-01".into(),
                tracked_contract: Some(ActorContract {
                    revision: 1,
                    details: Some(ContractDetails {
                        title: "医疗物资运输".into(),
                        ..Default::default()
                    }),
                }),
                uec_balance: 9_007_199_254_740_993,
                ..Default::default()
            }),
            ..Default::default()
        }),
        vehicle: Some(VehicleFrame {
            state: Some(VehicleState {
                name: "VEGA MOCK 504".into(),
                class_name: "VEGA_Test".into(),
                flight: Some(VehicleFlight {
                    state: Some(VehicleFlightState {
                        gear: Some(1),
                        ..Default::default()
                    }),
                    instruments: Some(VehicleFlightInstruments {
                        speed: 321.,
                        heading: 269.,
                        radar_altitude: 372.,
                        hydrogen_fuel: 0.72,
                        ..Default::default()
                    }),
                    ..Default::default()
                }),
                shields: Some(VehicleShields {
                    level: 0.75,
                    faces: vec![0.6, 0.9],
                }),
                ..Default::default()
            }),
        }),
        ..Default::default()
    }
}

// Synthetic allowlist only. This must never be used as a production button fallback.
fn deck_actions() -> sc_telemetry_mock::ListActions {
    let ids = [
        "v_toggle_landing_system",
        "v_lights",
        "v_light_amplification_toggle",
        "v_invoke_ping",
        "v_ifcs_vector_decoupling_toggle",
        "v_ifcs_speed_limiter_toggle",
        "v_ifcs_toggle_gforce_safety",
        "v_toggle_all_doors",
        "v_power_toggle_thrusters",
        "v_power_toggle_weapons",
        "v_power_toggle_shields",
        "v_eject",
    ];
    sc_telemetry_mock::ListActions::Ok(
        ids.into_iter()
            .map(|name| TriggerableAction {
                action_name: name.into(),
                category: if name.starts_with("v_power") {
                    "power"
                } else {
                    "flight"
                }
                .into(),
                holdable: name == "v_invoke_ping",
            })
            .collect(),
    )
}

// Each two-second segment repeats in a 20 s loop. Keep the vehicle present
// on the gunner frame so the display must check the seat, not just data presence.
fn r5(sequence: u64) -> TelemetryStreamResponse {
    let mut frame = observation(sequence);
    let actor = frame.actor.as_mut().unwrap().state.as_mut().unwrap();
    let ship = frame.vehicle.as_mut().unwrap().state.as_mut().unwrap();
    let active = |active| {
        Some(Availability {
            enabled: true,
            active,
        })
    };
    ship.flight.as_mut().unwrap().settings = Some(VehicleFlightSettings {
        ifcs_coupled: active(true),
        ifcs_speed_limiter: active(true),
        ifcs_g_safe: active(true),
        ifcs_cruise_mode: active(false),
        ..Default::default()
    });
    ship.doors = Some(VehicleDoorState {
        open_state: 2,
        lock_state: 2,
    });
    ship.power = Some(VehiclePowerState {
        powerplants: true,
        engines: true,
        weapons: true,
        coolers: true,
        life_support: true,
        gravity_generators: true,
        sensors: true,
        shield_generators: true,
        shield_emitters: true,
    });
    let phase = (sequence - 1) / 40 % 10;
    match phase {
        1..=5 => {
            ship.quantum_travel = Some(VehicleQuantumTravel {
                state: match phase {
                    4 => 4,
                    5 => 5,
                    _ => 3,
                },
                calibration_ratio: match phase {
                    1 => 0.9967,
                    2 => f32::NAN,
                    _ => 1.,
                },
                spool_ratio: if phase == 2 { 0.36 } else { 1. },
                eta_seconds: (phase == 4).then_some(108.),
                remaining_distance_m: (phase == 4).then_some(7_142_000.),
                ..Default::default()
            })
        }
        6 => {
            let flight = ship.flight.as_mut().unwrap();
            flight.state.as_mut().unwrap().gear = Some(3);
            let i = flight.instruments.as_mut().unwrap();
            i.radar_altitude = 24.;
            i.vertical_speed_indicator = -6.2;
        }
        7 => {
            actor.locomotion = 1;
            actor.crew_role = 0;
            actor.seat_name.clear();
            frame.vehicle = None;
        }
        8 => {
            actor.crew_role = 2;
            actor.seat_name = "Turret".into();
        }
        9 => {
            frame.game.as_mut().unwrap().state = 1;
            frame.actor = None;
            frame.vehicle = None;
        }
        _ => (),
    }
    frame
}

// Two seconds down, four seconds walking after treatment, then a new pilot entry.
// Deliberately no SPAWN or RESPAWN: field rescue is not a new character.
fn rescue_sequence(frames: &mut [TelemetryStreamResponse]) {
    for (i, frame) in frames.iter_mut().take(121).enumerate() {
        if i == 0 || i == 120 {
            frame.events = Some(EventsFrame {
                events: vec![GameEvent {
                    r#type: if i == 0 { 6 } else { 3 },
                }],
            });
        }
        if i < 120 {
            frame.vehicle = None;
            let actor = frame.actor.as_mut().unwrap();
            let state = actor.state.as_mut().unwrap();
            state.locomotion = 1;
            state.crew_role = 0;
            state.seat_name.clear();
            actor.vitals = Some(ActorVitals {
                health: Some(Gauge {
                    current: if i < 40 { 8.0 } else { 96.0 },
                    max: 100.0,
                }),
                oxygen: Some(Gauge {
                    current: 98.0,
                    max: 100.0,
                }),
                heart_rate: 72.0,
                ..Default::default()
            });
        }
    }
}

#[tokio::main]
async fn main() -> io::Result<()> {
    let mut lines = io::stdin().lock().lines();
    let Some(pass) = lines.next().transpose()? else {
        return Ok(());
    };
    assert!(!pass.is_empty());
    let mock = MockServer::builder()
        .passphrase(pass)
        .interval(Duration::from_millis(50))
        .frames((1..=1800).map(observation))
        .actions([("v_lights", "flight"), ("unmapped_test", "unknown")])
        .start()
        .await;
    println!("{}", mock.addr().port());
    io::stdout().flush()?;
    for line in lines {
        match line?.as_str() {
            "expire" => mock.reconfigure(|b| b.passphrase = Some(uuid::Uuid::new_v4().to_string())),
            // The mock snapshots its frame list at stream open. Configure before connecting.
            "alert" => mock.reconfigure(|b| {
                for frame in &mut b.frames {
                    if let Some(ship) = frame.vehicle.as_mut().and_then(|v| v.state.as_mut()) {
                        ship.annunciators = Some(VehicleAnnunciator {
                            misl: 5,
                            ..Default::default()
                        });
                    }
                }
            }),
            // Manual Windows tray check: five minutes of visibly changing synthetic input.
            "background" => mock.reconfigure(|b| {
                b.frames = (1..=6000)
                    .map(|n| {
                        let mut frame = observation(n);
                        let ship = frame.vehicle.as_mut().unwrap().state.as_mut().unwrap();
                        let seconds = n / 20;
                        ship.flight
                            .as_mut()
                            .unwrap()
                            .instruments
                            .as_mut()
                            .unwrap()
                            .speed = seconds as f32;
                        ship.annunciators = Some(VehicleAnnunciator {
                            misl: if seconds % 20 >= 17 { 5 } else { 1 },
                            ..Default::default()
                        });
                        frame
                    })
                    .collect();
            }),
            // R5 verification via the actual reducer, pairing and SSE projection.
            "r5" => mock.reconfigure(|b| {
                b.frames = (1..=1800).map(r5).collect();
                b.list_actions = deck_actions();
            }),
            "rescue" => mock.reconfigure(|b| rescue_sequence(&mut b.frames)),
            "counts" => {
                let c = mock.counters();
                println!(
                    "{} {} {}",
                    c.stream_opens,
                    c.list_actions_calls.len(),
                    c.trigger_calls.len()
                );
                io::stdout().flush()?;
            }
            _ => break,
        }
    }
    Ok(())
}
